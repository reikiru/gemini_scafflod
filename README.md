# gemini_scaffold

给 Gemini 桌面应用搭的通用脚手架，聚焦两件事：
1. 集中维护给 Gemini 使用的 `AGENTS.md` 协作规范（仓库提供脱敏模板 `AGENTS.md.example`）。
2. 提供沙盒外文件桥等工具，补齐 Gemini 客户端在联网、本地端口、进程观测、环境变量、凭据与后台长任务上的限制。

## 目录结构

```text
gemini_scaffold/
├── README.md                    项目总入口
├── AGENTS.md                    Gemini 协作规范（自用，可参考 AGENTS.md.example）
├── AGENTS.md.example            脱敏后的协作规范模板
├── 用法.md                      安装、命令清单、沙盒限制说明与安全边界
├── .gitignore
├── bridge/
│   ├── gx                           沙盒内通用客户端（同步、后台作业、探活、日志）
│   ├── gx.cmd                       Windows 客户端入口（优先 Python，沙盒无 Python 时自动回退 gx.ps1）
│   ├── gx.ps1                       Windows 零 Python 依赖纯 PowerShell 客户端（适配受限沙盒）
│   ├── daemon.py                    跨平台沙盒外常驻守护进程（白名单 exec + 后台作业池 + env.conf 热加载）
│   ├── allowlist.conf.example       macOS/Linux 白名单模板（本机复制为 allowlist.conf）
│   ├── allowlist.windows.conf.example Windows 白名单模板
│   ├── env.conf.example             宿主机密钥模板（本机复制为 env.conf，不入库）
│   ├── install.sh / uninstall.sh    macOS 注册/卸载 launchd 服务
│   └── install.ps1 / uninstall.ps1  Windows 注册/卸载计划任务自启服务
├── tools/
│   ├── web-search                   零依赖 Tavily / Exa 联网搜索 CLI
│   └── web-search.cmd               Windows 包装脚本
├── scripts/
│   ├── bootstrap-env.sh             macOS/Linux 同步搜索 API Key 到 bridge/env.conf
│   └── bootstrap-env.ps1            Windows 同步环境变量 API Key 到 bridge/env.conf
├── tests/                           零依赖跨平台 unittest 自动化测试套件
└── var/                             本机运行时数据：queue、done、jobs、log（不入库）
```

## 环境与依赖

| 项 | 要求 | 说明 |
|---|---|---|
| macOS / Windows | macOS（`launchd`）或 Windows 10/11（计划任务） | 也可在任意平台前台直接运行 `python bridge/daemon.py` |
| Python | 3.9 及以上 | 守护进程、客户端与测试均零第三方依赖 |
| 被桥接命令 | 视本机白名单而定 | 可通过环境变量 `GX_PATH` 自定义 `PATH`；Windows 自动忽略 `.exe`/`.cmd`/`.bat` 大小写差异 |

## 核心能力与设计要点

- **免弹窗穿透**：客户端不建立任何网络连接或 UNIX Socket，只读写 `var/` 下的队列文件，不触发 Gemini 的网络批准弹窗。
- **防注入执行**：守护进程直接 `exec` / `CreateProcess`，不经过 shell，参数不会被 shell 解释。
- **最小权限白名单 + 环境变量防护**：`bridge/allowlist.conf`（本机私有，不入库）按可执行名及前缀参数放行；`--env` 强制拒绝 `PATH`/`LD_*`/`DYLD_*`/`PYTHON*`/`COMSPEC`/`PATHEXT` 等危险变量。
- **异步后台作业与端到端探活**：支持 `gx bg`/`jobs`/`tail`/`kill` 管理后台长任务（macOS/Linux 按进程组终止，Windows 按 `taskkill /T /F` 进程树终止），支持 `gx ping` 探测宿主机真实 `HOME`/`PATH` 与守护进程状态。

详细安装、命令清单与测试方式见 [用法.md](用法.md)。
