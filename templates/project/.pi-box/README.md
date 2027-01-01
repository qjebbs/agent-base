# .pi-box/ —— 本项目开发容器（pi-box）配置

由 [pi-box](https://github.com/qjebbs/pi-box) 提供宿主 CLI 与镜像基底：一个隔离的、跑着 pi 的开发容器。
本目录需要随项目仓库提交。

## 两类文件

| 类别 | 文件 | 升级策略 |
|---|---|---|
| **程序部分**（pi-box 维护，勿改） | `.pi-box/setup` `README.md` | **强制升级**：`pibox init` / `pibox up` / `pibox zsh` 每次覆盖为 pi-box 当前版本 |
| **用户配置**（项目自有，随便改） | `.pi-box/docker/{Dockerfile,compose.yaml,project.env,pi-plugins.conf,post-create.sh,ready.sh}` | **不覆盖**：已存在保留，仅缺失时生成模板 |

所以升级 pi-box（`git -C ~/.pi-box pull`）后跑一次 `pibox zsh`，程序部分自动换代，用户配置不受影响。

## 快速开始

前置：Docker（含 `docker compose`）、git；宿主 `~/.zshrc` 里加一行
`source ~/.pi-box/host/shell`（`pibox` / `zsh` / `pi` / `herdr` 命令都由它提供）。

```bash
pibox init                   # 生成 .pi-box/ 脚手架（已存在则保留用户配置）
pibox zsh                    # 进容器 zsh（里面就是 pi 环境：可直接 pi 开 pi 会话）
# 让 AI 读仓库、按项目技术栈改 .pi-box/docker/Dockerfile / post-create.sh
pibox up --build && pibox zsh  # 重建并进入
```

日常：

```bash
pibox zsh             # 进容器 zsh（容器在跑就直接进，不重建、不重跑初始化）
pibox zsh make check  # 在容器里跑一条命令后退出
pibox up              # 只确保容器就绪（不进入；脚本/CI 用）
pibox down            # 停止并删除容器（命名卷保留）
pibox update-tools    # 按 versions.env 更新共享工具卷里的 pi / herdr
```

`.pi-box/setup` 是**一次性自举**入口：本机没有 pi-box 时按 `PI_BOX_URL` 自动 clone 到 `~/.pi-box`
并打印下一步（**不启动容器**）；新同事 clone 项目后先跑它即可。

> 克隆源默认 `https://github.com/qjebbs/pi-box.git`（见 `project.env` 的 `PI_BOX_URL`）；
> 留空则不自举，需手动 clone 到 `~/.pi-box`（或在 `project.env` 用 `PI_BOX_HOME` 指定位置）。

## 目录内容

| 文件 | 类别 | 作用 |
|---|---|---|
| `setup` | 程序 | 一次性自举：定位/克隆 pi-box，报成功并打印下一步（不启动容器） |
| `docker/Dockerfile` | 配置 | 项目镜像（`FROM ${BASE_IMAGE}` 之上装本项目工具链）——让 AI 帮你写 |
| `docker/compose.yaml` | 配置 | 项目容器定义（卷按项目隔离：`${PROJECT}-user-data`） |
| `docker/project.env` | 配置 | `PROJECT` / `PI_BOX_URL` 等项目参数 |
| `docker/pi-plugins.conf` | 配置 | 本项目选择的 Pi 插件（与 pi-box 基础清单取并集） |
| `docker/post-create.sh` | 配置 | 容器初始化钩子（装依赖；失败不写完成标记） |
| `docker/ready.sh` | 配置 | 就绪判据（`pibox up`/`pibox zsh` 用它判断是否要重跑初始化） |

项目级 shell 配置（可选，不进脚手架，需要时自己建）：

- `.pi-box/zshrc`：容器内 zsh 会 source 它（宿主不读）。
- `.pi-box/completions.zsh`：项目补全。

## 支持范围

- 宿主：Linux / macOS + zsh（Linux 上也可用 bash）。
- 容器内：Debian + bash 5，zsh 配置由容器 `~/.zshrc` 统一提供（history + 交互 + 可选的项目 `.pi-box/zshrc` / `.pi-box/completions.zsh`）。
- 不支持：Windows。

## 常见问题

- **找不到 pi-box** → 检查 `.pi-box/docker/project.env` 的 `PI_BOX_URL`，或在其中用 `PI_BOX_HOME` 指向已有仓库。
- **docker 守护进程未运行** → 启动 Docker Desktop 后重跑 `pibox zsh`。
- **更新 pi-box 后行为没变** → pi-box 是 git 仓库，`git -C ~/.pi-box pull` 即可；项目侧无需改动。
- **容器里 pi 一直不启动** → pi 是懒启动：宿主 `pi` 命令直接开、`herdr` attach 前会自动准备；也可以手动 `pibox zsh pi`。
