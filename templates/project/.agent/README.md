# .agent/ —— 本项目的开发容器配置

由 agent-base 提供宿主 CLI 与镜像基底，本目录需要随项目仓库提交。

## 两类文件

| 类别 | 文件 | 升级策略 |
|---|---|---|
| **程序部分**（agent-base 维护，勿改） | `.agent/up` `shell` `bootstrap.sh` `README.md`、`.agent/zsh/.agent-base.zshrc` `.zprofile` | **强制升级**：`agent init` 与 `agent up` 每次都会覆盖为 agent-base 当前版本 |
| **用户配置**（项目自有，随便改） | `.agent/docker/{Dockerfile,compose.yaml,project.env,pi-plugins.conf,post-create.sh,ready.sh}`、`.agent/zsh/.zshrc`、`.vscode/settings.json` | **不覆盖**：已存在就保留；仅缺失时生成模板 |

所以升级 agent-base（`git -C ~/.agent-base pull`）后，跑一次 `.agent/up` 就把程序部分换成最新版，用户配置不受影响。

## 支持范围

- 宿主：Linux / macOS + **VS Code 集成终端 + zsh**（工具链真正跑得通的环境）。
- 容器内：Debian + bash 5。
- 不支持：Windows、bash/其他 shell 终端。bash 下自动加载不了项目 shell 配置（无 `ZDOTDIR` 机制），直接跑 `./.agent/up` 即可。

## 快速开始

前置：Docker（含 `docker compose`）、git。

```bash
agent up --build      # 首次：构建 base + 项目镜像并启动容器，进入 zsh
agent up              # 之后：直接进容器 zsh
agent up make check   # 在容器里跑一条命令后退出
agent down            # 停止并删除容器（命名卷保留）
agent update-tools    # 按 versions.env 更新共享工具卷里的 pi / herdr
```

项目里只保留一个**薄引导** `.agent/up`：本机没有 agent-base 时负责自举 clone，然后转交 `agent up`（所以 `./.agent/up` 与 `agent up` 等价）；`.agent/down` 已废弃，统一用 `agent down`。

首次运行若本机没有 agent-base，`.agent/up` 会按 `project.env` 里的 `AGENT_BASE_URL` 自动克隆到
`~/.agent-base`（可用 `AGENT_BASE_HOME` 改位置）。**所以新同事 clone 完仓库只要跑 `.agent/up`。**

> 克隆源默认 `https://github.com/qjebbs/agent-base.git`（见 `project.env` 的 `AGENT_BASE_URL`）；留空则不自举，需手动 clone 并设置 `AGENT_BASE_HOME`。

## 目录内容

| 文件 | 类别 | 作用 |
|---|---|---|
| `up` | 程序 | 薄引导：解析/自举 agent-base 后转交 `agent up`（与 `agent up` 等价） |
| `bootstrap.sh` | 程序 | 解析 agent-base 位置；缺失时按 `AGENT_BASE_URL` clone |
| `shell` | 程序 | 宿主 `source .agent/shell` 得到 `zsh` / `pi` / `herdr` 命令 |
| `docker/Dockerfile` | 配置 | 项目镜像（`FROM ${BASE_IMAGE}` 之上装本项目工具链） |
| `docker/compose.yaml` | 配置 | 项目容器定义（卷按项目隔离：`${PROJECT}-user-data`） |
| `docker/project.env` | 配置 | `PROJECT` / `AGENT_BASE_URL` 等项目参数 |
| `docker/pi-plugins.conf` | 配置 | 本项目选择的 Pi 插件（与 agent-base 基础清单取并集） |
| `docker/post-create.sh` | 配置 | 容器初始化钩子（装依赖；失败不写完成标记） |
| `docker/ready.sh` | 配置 | 就绪判据（`agent up` 用它判断是否要重跑初始化） |

`.vscode/settings.json` 把 VS Code 集成终端的 `ZDOTDIR` 指到本项目 `.agent/zsh`（不设它终端只读 `~/.zshrc`，不会加载本项目的 shell 配置）；
`.agent/zsh/` 里 `.zshrc` 只负责 source `.agent-base.zshrc`（接回全局配置 + 挂 `.agent/shell`），
项目自有的 zsh 配置可以继续写在 `.agent/zsh/.zshrc` 里。

## 常见问题

- **我自己设过 ZDOTDIR（比如 `~/.config/zsh`）** → 项目会覆盖 VS Code 终端的 `ZDOTDIR`，`.agent/zsh/.agent-base.zshrc` 会按 `AGENT_USER_ZDOTDIR` → `USER_ZDOTDIR` → `~/.zshenv` 里设的 `ZDOTDIR` → `$HOME` 的顺序找回原目录并接回它的 `.zshrc`；也可在项目 `.agent/zsh/.zshrc`（hook 之前）写 `export AGENT_USER_ZDOTDIR=~/.config/zsh` 显式指定。

- **找不到 agent-base** → 检查 `.agent/docker/project.env` 的 `AGENT_BASE_URL`，或设 `AGENT_BASE_HOME` 指向已有仓库。
- **docker 守护进程未运行** → 启动 Docker Desktop 后重跑 `.agent/up`。
- **更新 agent-base 后行为没变** → agent-base 是 git 仓库，`git -C ~/.agent-base pull` 即可；项目侧无需改动。
