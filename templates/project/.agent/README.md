# .agent/ —— 本项目的开发容器配置

由 agent-base 提供宿主 CLI 与镜像基底，本目录是**项目自有**的接入文件，需随仓库提交。

## 支持范围

- 宿主：Linux / macOS + **VS Code 集成终端 + zsh**（工具链真正跑得通的环境）。
- 容器内：Debian + bash 5。
- 不支持：Windows、bash/其他 shell 终端。bash 下自动加载不了项目 shell 配置（无 `ZDOTDIR` 机制），直接跑 `./.agent/up` 即可。

## 快速开始

前置：Docker（含 `docker compose`）、git。

```bash
.agent/up --build     # 首次：构建 base + 项目镜像并启动容器，进入 zsh
.agent/up             # 之后：直接进容器 zsh
.agent/up make check  # 在容器里跑一条命令后退出
.agent/down           # 停止并删除容器（命名卷保留）
```

首次运行若本机没有 agent-base，`.agent/up` 会按 `project.env` 里的 `AGENT_BASE_URL` 自动克隆到
`~/.agent-base`（可用 `AGENT_BASE_HOME` 改位置）。**所以新同事 clone 完仓库只要跑 `.agent/up`。**

> 克隆源默认 `https://github.com/qjebbs/agent-base.git`（见 `project.env` 的 `AGENT_BASE_URL`）；留空则不自举，需手动 clone 并设置 `AGENT_BASE_HOME`。

## 目录内容

| 文件 | 作用 |
|---|---|
| `up` / `down` | 容器入口（转发到 agent-base 宿主 CLI；`up` 负责自举） |
| `bootstrap.sh` | 解析 agent-base 位置；缺失时按 `AGENT_BASE_URL` clone |
| `shell` | 宿主 `source .agent/shell` 得到 `zsh` / `pi` / `herdr` 命令 |
| `docker/Dockerfile` | 项目镜像（`FROM ${BASE_IMAGE}` 之上装本项目工具链） |
| `docker/compose.yaml` | 项目容器定义（卷按项目隔离：`${PROJECT}-user-data`） |
| `docker/project.env` | `PROJECT` / `AGENT_BASE_URL` 等项目参数 |
| `docker/pi-plugins.conf` | 本项目选择的 Pi 插件（与 agent-base 基础清单取并集） |
| `docker/post-create.sh` | 容器初始化钩子（装依赖；失败不写完成标记） |
| `docker/ready.sh` | 就绪判据（`agent up` 用它判断是否要重跑初始化） |

`.vscode/settings.json` 把 VS Code 集成终端的 `ZDOTDIR` 指到本项目 `.vscode/shell`（不设它终端只读 `~/.zshrc`，不会加载本项目的 shell 配置）；
`.vscode/shell/` 里 `.zshrc` 只负责 source `.agent-base.zshrc`（接回全局配置 + 挂 `.agent/shell`），
项目自有的 zsh 配置可以继续写在 `.vscode/shell/.zshrc` 里。

## 常见问题

- **找不到 agent-base** → 检查 `.agent/docker/project.env` 的 `AGENT_BASE_URL`，或设 `AGENT_BASE_HOME` 指向已有仓库。
- **docker 守护进程未运行** → 启动 Docker Desktop 后重跑 `.agent/up`。
- **更新 agent-base 后行为没变** → agent-base 是 git 仓库，`git -C ~/.agent-base pull` 即可；项目侧无需改动。
