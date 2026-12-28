@echo off
setlocal
set "PYTHONUTF8=1"
set "PYTHONIOENCODING=utf-8"
where python >nul 2>&1
if %errorlevel%==0 (
    python "%~dp0web-search" %*
    exit /b %errorlevel%
)
where py >nul 2>&1
if %errorlevel%==0 (
    py -3 "%~dp0web-search" %*
    exit /b %errorlevel%
)
echo Python 3 (python or py) not found. 1>&2
exit /b 127
