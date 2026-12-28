# Gemini Scaffold: Pure-PowerShell file-queue bridge client (zero Python dependency).
# Works inside restricted Windows sandboxes where user-installed Python is not on PATH.
# Intentionally no param() block so flags like -- and -t pass through verbatim in $args.
[string[]]$CliArgs = @($args)

$ErrorActionPreference = "Stop"
[Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false)

$Root = if ($env:GX_ROOT) { $env:GX_ROOT } else { (Resolve-Path (Join-Path $PSScriptRoot "..")).Path }
$VarDir = Join-Path $Root "var"
$QueueDir = Join-Path $VarDir "queue"
$DoneDir = Join-Path $VarDir "done"
$JobsDir = Join-Path $VarDir "jobs"
$LogFile = Join-Path $VarDir "log\bridge.log"
$Allowlist = Join-Path $Root "bridge\allowlist.conf"

$DefaultTimeout = if ($env:GX_TIMEOUT) { [double]$env:GX_TIMEOUT } else { 120.0 }
$WaitSlack = 15.0
$Utf8NoBom = [System.Text.UTF8Encoding]::new($false)

$HelpText = @"
gx - Gemini host command bridge client (PowerShell)

Usage:
  gx [options] [--] <cmd> [args...]
  gx bg [--json] [-e K=V] [--] <cmd> ...   Start background job, return job_id
  gx jobs [--json]                         List background jobs
  gx tail <job_id> [-n lines]              Tail background job log (default 40)
  gx kill <job_id>                         Kill background job tree
  gx ping [--json]                         End-to-end health check
  gx status                                Show local pid, queue depth, allowlist
  gx log [-n lines]                        Show audit log (default 40)

Options:
  -t, --timeout <sec>        Sync command timeout (default 120 or GX_TIMEOUT)
  -o, --stdout-file <path>   Write raw stdout to file
  -e, --env <KEY=VAL>        Pass safe environment variable (repeatable)
  -h, --help                 Show this help
"@

function Submit-BridgeReq {
    param(
        [hashtable]$Req,
        [double]$WaitTimeout
    )
    if (-not (Test-Path $QueueDir)) { New-Item -ItemType Directory -Path $QueueDir -Force | Out-Null }
    if (-not (Test-Path $DoneDir)) { New-Item -ItemType Directory -Path $DoneDir -Force | Out-Null }

    $ts = (Get-Date).ToString("yyyyMMddTHHmmss")
    $rand = [Guid]::NewGuid().ToString("N").Substring(0, 6)
    $reqId = "$ts-$rand"
    $Req["id"] = $reqId

    $json = $Req | ConvertTo-Json -Depth 10 -Compress
    $tmpPath = Join-Path $QueueDir "$reqId.tmp"
    $reqPath = Join-Path $QueueDir "$reqId.json"
    [System.IO.File]::WriteAllText($tmpPath, $json, $Utf8NoBom)

    for ($attempt = 0; $attempt -lt 5; $attempt++) {
        try {
            Move-Item -Path $tmpPath -Destination $reqPath -Force
            break
        } catch {
            if ($attempt -eq 4) { throw }
            Start-Sleep -Milliseconds (10 * ($attempt + 1))
        }
    }

    $respPath = Join-Path $DoneDir "$reqId.json"
    $deadline = [DateTime]::UtcNow.AddSeconds($WaitTimeout)
    while ([DateTime]::UtcNow -lt $deadline) {
        if (Test-Path $respPath) {
            for ($i = 0; $i -lt 20; $i++) {
                try {
                    $raw = [System.IO.File]::ReadAllText($respPath, $Utf8NoBom)
                    if ($raw) {
                        return ($raw | ConvertFrom-Json)
                    }
                } catch {
                    Start-Sleep -Milliseconds 50
                }
            }
            return [pscustomobject]@{ exit = 98; error = "Corrupted response file" }
        }
        Start-Sleep -Milliseconds 50
    }

    return [pscustomobject]@{
        exit  = 97
        error = "Timeout: no response within $([int]$WaitTimeout)s. Bridge daemon may not be running."
    }
}

function Write-Denied {
    param($Resp)
    $errMsg = if ($Resp.error) { [string]$Resp.error } else { "" }
    [Console]::Error.WriteLine("Denied by bridge policy: $errMsg")
    [Console]::Error.WriteLine("Edit allowlist to permit: $Allowlist")
    return 126
}

if (-not $CliArgs -or $CliArgs.Count -eq 0 -or $CliArgs[0] -in @("-h", "--help", "help")) {
    Write-Output $HelpText
    exit 0
}

$sub = $CliArgs[0]
$rest = if ($CliArgs.Count -gt 1) { $CliArgs[1..($CliArgs.Count - 1)] } else { @() }

if ($sub -eq "ping") {
    $asJson = $rest -contains "--json"
    $resp = Submit-BridgeReq -Req @{ action = "ping" } -WaitTimeout 10.0
    if (($resp.exit -ne 0) -or (-not $resp.ok)) {
        [Console]::Error.WriteLine($(if ($resp.error) { $resp.error } else { "ping failed" }))
        exit $(if ($resp.exit) { [int]$resp.exit } else { 1 })
    }
    if ($asJson) {
        $obj = [ordered]@{
            ok          = $true
            pid         = $resp.pid
            uptime_sec  = $resp.uptime_sec
            home        = $resp.home
            path        = $resp.path
            rules_count = $resp.rules_count
            active_jobs = $(if ($null -ne $resp.active_jobs) { $resp.active_jobs } else { 0 })
        }
        Write-Output ($obj | ConvertTo-Json -Compress)
    } else {
        $aj = if ($null -ne $resp.active_jobs) { $resp.active_jobs } else { 0 }
        Write-Output "pong pid=$($resp.pid) uptime=$($resp.uptime_sec)s rules=$($resp.rules_count) active_jobs=$aj"
        Write-Output "home: $($resp.home)"
        Write-Output "path: $($resp.path)"
    }
    exit 0
}

if ($sub -eq "status") {
    $pidFile = Join-Path $VarDir "bridge.pid"
    Write-Output "Root: $Root"
    if (Test-Path $pidFile) {
        $pidStr = ([System.IO.File]::ReadAllText($pidFile, $Utf8NoBom)).Trim()
        $alive = $false
        if ($pidStr -match '^\d+$') {
            $proc = Get-Process -Id ([int]$pidStr) -ErrorAction SilentlyContinue
            if ($proc) { $alive = $true }
        }
        Write-Output "Daemon: pid=$pidStr $(if ($alive) { 'running' } else { 'stopped (stale pid file)' })"
    } else {
        Write-Output "Daemon: not running"
    }
    $qCount = if (Test-Path $QueueDir) { @(Get-ChildItem -Path $QueueDir -Filter "*.json" -ErrorAction SilentlyContinue).Count } else { 0 }
    Write-Output "Pending queue: $qCount"
    Write-Output "Allowlist: $Allowlist $(if (Test-Path $Allowlist) { '(present)' } else { '(missing)' })"
    exit 0
}

if ($sub -eq "log") {
    $lines = 40
    if ($rest.Count -ge 2 -and $rest[0] -eq "-n") { $lines = [int]$rest[1] }
    if (-not (Test-Path $LogFile)) {
        Write-Output "No log file yet"
        exit 0
    }
    Get-Content -Path $LogFile -Encoding UTF8 -Tail $lines
    exit 0
}

if ($sub -eq "jobs") {
    $asJson = $rest -contains "--json"
    $resp = Submit-BridgeReq -Req @{ action = "jobs" } -WaitTimeout 10.0
    if ($resp.exit -ne 0) {
        [Console]::Error.WriteLine($(if ($resp.error) { $resp.error } else { "Failed to query jobs" }))
        exit $(if ($resp.exit) { [int]$resp.exit } else { 1 })
    }
    $jobs = @($resp.jobs)
    if ($asJson) {
        Write-Output (ConvertTo-Json -InputObject $jobs -Depth 10 -Compress)
        exit 0
    }
    if ($jobs.Count -eq 0) {
        Write-Output "No background jobs"
        exit 0
    }
    foreach ($j in $jobs) {
        $cmdStr = ($j.argv -join " ")
        Write-Output "$($j.job_id)`t$($j.status)`tpid=$($j.pid)`texit=$($j.exit)`t$($j.elapsed_sec)s`t$cmdStr"
    }
    exit 0
}

if ($sub -eq "tail") {
    if ($rest.Count -lt 1) {
        [Console]::Error.WriteLine("Usage: gx tail <job_id> [-n lines]")
        exit 2
    }
    $jobId = $rest[0]
    if ($jobId -match '[/\\]' -or $jobId -like '*..*') {
        [Console]::Error.WriteLine("Invalid job_id")
        exit 2
    }
    $lines = 40
    if ($rest.Count -ge 3 -and $rest[1] -eq "-n") { $lines = [int]$rest[2] }
    $logPath = Join-Path $JobsDir "$jobId.log"
    if (-not (Test-Path $logPath)) {
        [Console]::Error.WriteLine("Job log not found: $logPath")
        exit 1
    }
    Get-Content -Path $logPath -Encoding UTF8 -Tail $lines
    exit 0
}

if ($sub -eq "kill") {
    if ($rest.Count -lt 1) {
        [Console]::Error.WriteLine("Usage: gx kill <job_id>")
        exit 2
    }
    $resp = Submit-BridgeReq -Req @{ action = "kill_job"; job_id = $rest[0] } -WaitTimeout 15.0
    if ($resp.exit -ne 0) {
        [Console]::Error.WriteLine($(if ($resp.error) { $resp.error } else { "Kill failed" }))
        exit $(if ($resp.exit) { [int]$resp.exit } else { 1 })
    }
    Write-Output "job_id=$($resp.job_id) status=$($resp.status)"
    exit 0
}

if ($sub -eq "bg") {
    $asJson = $false
    $envMap = @{}
    $i = 0
    while ($i -lt $rest.Count) {
        $arg = $rest[$i]
        if ($arg -eq "--") { $i++; break }
        if ($arg -eq "--json") { $asJson = $true; $i++; continue }
        if ($arg -in @("-e", "--env")) {
            if ($i + 1 -ge $rest.Count) { [Console]::Error.WriteLine("Missing --env value"); exit 2 }
            $pair = $rest[$i + 1]
            $eq = $pair.IndexOf("=")
            if ($eq -le 0) { [Console]::Error.WriteLine("Invalid --env format: $pair"); exit 2 }
            $envMap[$pair.Substring(0, $eq)] = $pair.Substring($eq + 1)
            $i += 2
            continue
        }
        break
    }
    $realArgv = if ($i -lt $rest.Count) { @($rest[$i..($rest.Count - 1)]) } else { @() }
    if ($realArgv.Count -eq 0) {
        [Console]::Error.WriteLine("Usage: gx bg [--json] [-e K=V] [--] <cmd> [args...]")
        exit 2
    }
    $req = @{ action = "bg"; argv = $realArgv; cwd = (Get-Location).Path }
    if ($envMap.Count -gt 0) { $req["env"] = $envMap }
    $resp = Submit-BridgeReq -Req $req -WaitTimeout 15.0
    if ($resp.denied) { exit (Write-Denied $resp) }
    if ($resp.exit -ne 0) {
        [Console]::Error.WriteLine($(if ($resp.error) { $resp.error } else { "Background start failed" }))
        exit $(if ($resp.exit) { [int]$resp.exit } else { 1 })
    }
    if ($asJson) {
        Write-Output ([ordered]@{ job_id = $resp.job_id; pid = $resp.pid; log_file = $resp.log_file } | ConvertTo-Json -Compress)
    } else {
        Write-Output "job_id=$($resp.job_id) pid=$($resp.pid)"
        Write-Output "log: $($resp.log_file)"
    }
    exit 0
}

# Default: synchronous exec
$timeout = $DefaultTimeout
$stdoutFile = $null
$envMap = @{}
$i = 0
while ($i -lt $CliArgs.Count) {
    $arg = $CliArgs[$i]
    if ($arg -eq "--") { $i++; break }
    if ($arg -in @("-t", "--timeout")) {
        if ($i + 1 -ge $CliArgs.Count) { [Console]::Error.WriteLine("Missing --timeout value"); exit 2 }
        $timeout = [double]$CliArgs[$i + 1]
        $i += 2
        continue
    }
    if ($arg -in @("-o", "--stdout-file")) {
        if ($i + 1 -ge $CliArgs.Count) { [Console]::Error.WriteLine("Missing --stdout-file value"); exit 2 }
        $stdoutFile = [System.IO.Path]::GetFullPath($CliArgs[$i + 1])
        $i += 2
        continue
    }
    if ($arg -in @("-e", "--env")) {
        if ($i + 1 -ge $CliArgs.Count) { [Console]::Error.WriteLine("Missing --env value"); exit 2 }
        $pair = $CliArgs[$i + 1]
        $eq = $pair.IndexOf("=")
        if ($eq -le 0) { [Console]::Error.WriteLine("Invalid --env format: $pair"); exit 2 }
        $envMap[$pair.Substring(0, $eq)] = $pair.Substring($eq + 1)
        $i += 2
        continue
    }
    break
}

$realArgv = if ($i -lt $CliArgs.Count) { @($CliArgs[$i..($CliArgs.Count - 1)]) } else { @() }
if ($realArgv.Count -eq 0) {
    Write-Output $HelpText
    exit 0
}

$req = @{
    action  = "exec"
    argv    = $realArgv
    cwd     = (Get-Location).Path
    timeout = $timeout
}
if ($stdoutFile) { $req["stdout_file"] = $stdoutFile }
if ($envMap.Count -gt 0) { $req["env"] = $envMap }

$resp = Submit-BridgeReq -Req $req -WaitTimeout ($timeout + $WaitSlack)
if ($resp.denied) { exit (Write-Denied $resp) }
if ($resp.error -and ($resp.exit -in @(97, 98, 99, 127))) {
    [Console]::Error.WriteLine($resp.error)
    exit ([int]$resp.exit)
}

if ($stdoutFile -and $resp.stdout_file) {
    Write-Output $resp.stdout_file
    [Console]::Error.WriteLine("($($resp.bytes) bytes)")
} elseif ($resp.stdout) {
    [Console]::Out.Write([string]$resp.stdout)
}

if ($resp.stderr) {
    [Console]::Error.Write([string]$resp.stderr)
}
if ($resp.error) {
    [Console]::Error.WriteLine("")
    [Console]::Error.WriteLine([string]$resp.error)
}
if ($resp.timed_out) {
    [Console]::Error.WriteLine("")
    [Console]::Error.WriteLine("Command timed out and was killed")
    exit 124
}

exit $(if ($null -ne $resp.exit) { [int]$resp.exit } else { 0 })
