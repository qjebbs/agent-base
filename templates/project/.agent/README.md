# .agent/ —— 本项目的开发容器配置

由 agent-base 提供宿主 CLI 与镜像基底，本目录需要随项目仓库提交。

## 两类文件

| 类别 | 文件 | 升级策略 |
|---|---|---|
| **程序部分**（agent-base 维护，勿改） | `.agent/setup` `README.md` | **强制升级**：`agent init` 与 `agent up`/`agent zsh` 每次都会覆盖为 agent-base 当前版本 |
| **用户配置**（项目自有，随便改） | `.agent/docker/{Dockerfile,compose.yaml,project.env,pi-plugins.conf,post-create.sh,ready.sh}` | **不覆盖**：已存在就保留；仅缺失时生成模板 |

所以升级 agent-base（`git -C ~/.agent-base pull`）后，跑一次 `agent zsh` 就把程序部分换成最新版，用户配置不受影响。

## 支持范围

- 宿主：Linux / macOS + zsh（Linux 上也可用 bash；`agent` / `zsh` / `pi` / `herdr` 命令由宿主 `~/.zshrc` 里 `source ~/.agent-base/host/shell` 提供）。
- 容器内：Debian + bash 5，zsh 配置由容器 `~/.zshrc` 统一提供（history + 交互 + 可选的项目级 `.agent/zshrc` / `.agent/completions.zsh`）。
- 不支持：Windows。

## 宿主一次性准备

```zsh
# ~/.zshrc 里加一行（全局生效，多项目通用）
source ~/.agent-base/host/shell
```

## 快速开始

前置：Docker（含 `docker compose`）、git。

```bash
agent up --build && agent zsh  # 首次：构建 base + 项目镜像、起容器并进入 zsh
agent zsh             # 之后：直接进容器 zsh
agent zsh make check  # 在容器里跑一条命令后退出
agent down            # 停止并删除容器（命名卷保留）
agent up              # 只确保容器就绪（不进入；脚本/CI 用）
agent update-tools    # 按 versions.env 更新共享工具卷里的 pi / herdr
```

项目里的 `.agent/setup` 是**一次性自举**入口：本机没有 agent-base 时按 `AGENT_BASE_URL` 自动 clone，
打印后续提示后退出（**不启动容器**，容器操作一律用 `agent` 命令）。

首次运行若本机没有 agent-base，`.agent/setup` 会按 `project.env` 里的 `AGENT_BASE_URL` 自动克隆到
`~/.agent-base`。新同事 clone 完仓库先跑 `.agent/setup` 自举，再按提示
`source` 一次 host/shell，之后 `agent zsh`（或 `agent up` 只确保就绪）。

> 克隆源默认 `https://github.com/qjebbs/agent-base.git`（见 `project.env` 的 `AGENT_BASE_URL`）；留空则不自举，需手动 clone 到 `~/.agent-base`（或在 `project.env` 用 `AGENT_BASE_HOME` 指定位置）。

## 目录内容

| 文件 | 类别 | 作用 |
|---|---|---|
| `setup` | 程序 | 一次性自举：定位/克隆 agent-base，报成功并打印下一步（不启动容器） |
| `docker/Dockerfile` | 配置 | 项目镜像（`FROM ${BASE_IMAGE}` 之上装本项目工具链） |
| `docker/compose.yaml` | 配置 | 项目容器定义（卷按项目隔离：`${PROJECT}-user-data`） |
| `docker/project.env` | 配置 | `PROJECT` / `AGENT_BASE_URL` 等项目参数 |
| `docker/pi-plugins.conf` | 配置 | 本项目选择的 Pi 插件（与 agent-base 基础清单取并集） |
| `docker/post-create.sh` | 配置 | 容器初始化钩子（装依赖；失败不写完成标记） |
| `docker/ready.sh` | 配置 | 就绪判据（`agent up`/`agent zsh` 用它判断是否要重跑初始化） |

项目级 shell 配置（可选，不进脚手架，需要时自己建）：
- `.agent/zshrc`：容器内 zsh 会 source 它（宿主不读）。
- `.agent/completions.zsh`：项目补全。

## 常见问题

- **找不到 agent-base** → 检查 `.agent/docker/project.env` 的 `AGENT_BASE_URL`，或在其中用 `AGENT_BASE_HOME` 指向已有仓库。
- **docker 守护进程未运行** → 启动 Docker Desktop 后重跑 `agent zsh`。
- **更新 agent-base 后行为没变** → agent-base 是 git 仓库，`git -C ~/.agent-base pull` 即可；项目侧无需改动。
- **容器里 pi 一直不启动** → pi 是懒启动：宿主 `pi` 命令直接开、`herdr` attach 前会自动准备；也可以手动 `agent zsh pi`。
