# agent-base

**开发容器基底：Node 基础镜像 + 常用 CLI 的共享基座，项目在它之上 `FROM` 叠加并复用同一套宿主入口与容器运行时。**

## 用法

**宿主一次性准备**
- 把本仓库放在 `~/.agent-base`（或设 `AGENT_BASE_HOME` 指向仓库路径）。
- 在宿主 `~/.zshrc` 加一行 `source ~/.agent-base/host/shell` → 得到 `agent` / `zsh` / `pi` / `herdr`（按当前目录向上找项目，多项目通用）。
- 宿主存在 `~/.gitconfig`（只读挂入容器，沿用提交者身份）。

**新项目接入**
- 在项目根跑 `agent init` → 生成 `.agent/` 与 `.vscode/` 脚手架，分两类：**程序部分**（agent-base 维护，强制升级）、**用户配置**（项目自有，不覆盖）。详见 `.agent/README.md`。
- 改 `.agent/docker/project.env` → 填 `PROJECT`（决定容器名 `<PROJECT>-pi`、卷名、容器内路径 `/workspaces/<PROJECT>`）与 `AGENT_BASE_URL`（默认已是 `https://github.com/qjebbs/agent-base.git`）；语言卷在 `.agent/docker/compose.yaml` 里声明，由 compose 按项目隔离创建。
- 改 `.agent/docker/Dockerfile` → 在 `FROM agent-base` 之上装本项目语言工具链；装系统包时切 `USER root`，装完切回 `USER pi`。
- 改 `.agent/docker/post-create.sh` → 同步语言依赖（失败不写完成标记）；改 `.agent/docker/ready.sh` → 写就绪判据。
- 跑 `.agent/up --build` → 构建 base（缺失/变更时）与项目镜像并启动容器。
- `.agent/` 与 `.vscode/`（含 `.agent/zsh/` 与 `.vscode/settings.json`）**应随项目仓库提交**；其中 `.agent/README.md` 是给同事看的上手说明。`.vscode/settings.json` 里的 `terminal.integrated.env.*` 把 `ZDOTDIR` 指到 `${workspaceFolder}/.agent/zsh`，VS Code 集成终端才会读项目自己的 `.zshrc`。
  （agent-base 本仓库例外：启动它自己的开发容器所用的 `.agent/`、`.vscode/` 由 `agent init` 生成、已在 `.gitignore` 里，不入库。）

**脚手架两类文件（升级策略）**
- **程序部分**（agent-base 维护，勿改）：`.agent/up`（薄引导）、`.agent/shell`、`.agent/bootstrap.sh`、`.agent/README.md`、`.agent/zsh/.agent-base.zshrc`、`.agent/zsh/.zprofile`。
  `agent init` **和** `agent up` 都会将其强制覆盖为当前 agent-base 的最新版——所以升级 agent-base（`git -C ~/.agent-base pull`）后再跑一次 `.agent/up`，程序部分自动换代。
- **用户配置**（项目自有，随便改）：`.agent/docker/{Dockerfile,compose.yaml,project.env,pi-plugins.conf,post-create.sh,ready.sh}`、`.agent/zsh/.zshrc`、`.vscode/settings.json`。已存在就保留，仅缺失时生成模板；`.agent/zsh/.zshrc` 若不接 hook 只会幂等追加一行 source。

**新同事上手（零前置）**
- clone 项目仓库 → 直接跑 `.agent/up`。本机没有 agent-base 时，`.agent/up` 按 `AGENT_BASE_URL` 自动 clone 到 `~/.agent-base`（可用 `AGENT_BASE_HOME` 改位置）再继续；之后照常进容器。
- `source .agent/shell`（宿主 zsh）只解析位置不克隆（不在 shell 启动时联网）；找不到时会提示先跑 `.agent/up`。

**项目内入口**
- `agent up`（= `./.agent/up`）→ 进容器 zsh（容器在跑就直接进，不重建、不重跑初始化）。
- `.agent/up <命令>` → 在容器里执行一条命令后退出（如 `make check`）。
- `.agent/up --build` → 重建 base（已变更时）与项目镜像、重建容器。
- `.agent/up --init` → 强制重跑初始化（`post-create.sh`）。
- `agent down` → 停止并删除容器（命名卷保留）。（项目里的 `.agent/down` 已废弃，`agent init`/`up` 会自动删掉旧文件）
- `source .agent/shell` → 宿主得到 `zsh` / `pi` / `herdr`。

**工具升级（不重建镜像）**
- 改 `versions.env` 的 `PI_VERSION` / `HERDR_VERSION` → 任一项目跑一次 `.agent/up`（自动把新版装进共享工具卷），或在项目里跑 `agent update-tools`。
- 已经运行的 pi 进程退出重进即换新版；新起的进程立即用新版。

**共享模型配置**
- 宿主 `~/.agent-shared/` 挂进每个容器 → `auth.json`、`models.json`、`models-store.json`、`vision.json` 在容器内软链到共享目录，所有项目共用一份（`pi auth login` 改一次全项目生效）。
- 默认模型等共享偏好放 `~/.agent-shared/settings.shared.json`（模型键合并进各项目 `settings.json`）。
- 每项目独立的会话、插件、trust、history、ssh 在项目卷 `<PROJECT>-user-data` 与 `.agent-data`；pi/herdr 二进制在共享卷 `agent-tools`（容器内 `/home/pi/.local`）。

## 目录内容

- `image/Dockerfile` → base 镜像（Node + 系统 CLI + 用户 `pi` + zsh），只在基础系统变更时重建。
- `scripts/` → 容器侧通用脚本，运行时只读挂载到容器 `/opt/agent-base/scripts`：`entrypoint.sh`、`ensure-pi.sh`、`ensure-tools.sh`、`init-user-data.sh`、`sync-pi-plugins.sh`、`post-create.sh`、`zsh-history.zsh`、`zsh-interactive.zsh`、`pi-plugins.conf`；`scripts/lib/common.sh` 是宿主与容器共用的函数库（`sha256_of` 等），`scripts/lib/herdr.sh` 是 herdr server 检测/拉起的容器侧公共函数（entrypoint 与 ensure-pi 共用）。
- `host/agent` → 宿主 CLI 薄分发器；逻辑在 `host/lib/`：`common.sh`（公共函数）、`config.sh`（项目配置/前置检查/compose 定位）、`image.sh`（base 镜像构建链）、`container.sh`（exec/工具升级/就绪检查/herdr/进容器）、`scaffold.sh`（程序部分与用户配置脚手架）、`commands.sh`（`init`/`up`/`down`/`update-tools` 实现）。
- `host/shell` → 宿主 shell 函数（`agent` / `zsh` / `pi` / `herdr`，按当前目录找项目）。
- `templates/project/` → `agent init` 复制的项目脚手架。
- `scripts/pi-plugins.conf` → Pi 插件**基础清单**（所有项目共用：pi-zh-cn / pi-omlx / pi-context-view）；其它插件由各项目在 `.agent/docker/pi-plugins.conf` 里自选。
- `versions.env` → 共享工具卷里 pi / herdr 的目标版本。

## 支持范围

只支持下面这套组合，其余环境不保证能用：

| 维度 | 支持 | 不支持 |
|---|---|---|
| 宿主系统 | Linux、macOS（Intel / Apple Silicon） | Windows（含 WSL 外的原生环境） |
| 宿主 shell | **zsh**（由 VS Code 集成终端经 `ZDOTDIR` 自动加载 `.agent/zsh`） | bash / fish / 其他（自动加载不了，只能手动 `./.agent/up`） |
| 终端 | VS Code 集成终端（`.vscode/settings.json` 注入 `ZDOTDIR`） | 其他终端/IDE（需自行在 zsh 启动文件里 `source <项目>/.agent/shell`） |
| 容器内 | Debian + bash 5（容器只跑 Linux） | — |

- 宿主依赖：`docker`（含 `docker compose` 或 `docker-compose`）、`git`、`shasum` 或 `sha256sum`（必有其一）。容器内依赖 `jq` / `curl` / `npm`（base 镜像已包含）。
- 宿主脚本用 bash（兼容 macOS 自带 bash 3.2：不用 `declare -A`/`mapfile`/`${v,,}` 等 4+ 特性）；`.agent/zsh/*` 与 `.agent/shell` 只支持 zsh（用 `ZDOTDIR` 机制，bash 无对应机制）。
- bash 用户：不提供自动加载（试过 `bash --rcfile` 的 `agent-bash` profile，体验与 zsh 不一致，已摹弃）；直接用 `./.agent/up` 进容器即可。

## 测试

- 跑全部：`bash tests/run.sh`；按文件名子串过滤：`bash tests/run.sh zsh`。
- 用例：
  - `test-cli.sh`：`agent init` 脚手架、程序部分强制刷新 / 用户配置保留、`.zshrc` hook 幂等、`settings.json` 合并、`.vscode/shell` 迁移（含冲突保留）、`.agent/down` 清理
  - `test-host-shell.sh`：项目根识别（`project.env` / `.agent/up`）、bash + zsh、`agent` 函数
  - `test-bootstrap.sh`：`agent_base_resolve` 优先级、`--clone` 自举（本地 git 仓库模拟远端）、`.agent/up` 转交 CLI
  - `test-zsh-rc.sh`：`ZDOTDIR` 接回优先级（`AGENT_USER_ZDOTDIR` / `USER_ZDOTDIR` / `~/.zshenv` / `$HOME`）、幂等、`.zprofile`
  - `test-container-scripts.sh`：`sha256_of`、`ensure-tools --check`、`sync-pi-plugins` 增删语义、`init-user-data` 链接与 `--force` 迁移
  - `test-host-lifecycle.sh`：假 docker 验证 `up` / `down` / `update-tools` 调用编排与缓存判断
  - `test-entrypoint.sh`：入口看护循环（herdr/pi 自动补齐、pi 退出后自动重开、工具安装失败重试且不退出容器）
- 设计：纯 bash（兼容 macOS 自带 bash 3.2）；每个用例用 `mktemp` 沙箱 + 假 HOME / 假 docker / 假 pi，不碰真实环境和 docker；缺 `git` / `jq` / `zsh` 时相关断言自动跳过（退出码 77）。

## 注意事项

- **生命周期**：容器主进程是 `scripts/entrypoint.sh` 的看护循环（永不退出）——`pi` 是 herdr pane 里的子进程，**pi 退出不会让容器退出**，空闲 5s 内会被自动重开；herdr server 挂了会被重新拉起；共享工具装不上也会周期重试。容器本身若被停止/重建，靠 compose 的 `restart: unless-stopped` 自动拉起，重启后入口同样自动回到「herdr + pi」就绪状态（`agent up` 也会顺手补齐）。
- 项目 Dockerfile 保持 `FROM ${BASE_IMAGE}`、继承 `USER pi`；覆盖入口或用户会破坏容器入口常驻的 herdr + pi。
- 升级 pi/herdr 后，正在运行的 pi 进程需要退出重进（或杀掉后等看护循环自动重开）；herdr server 由容器入口看护，退出后会被自动重启。
- 共享工具卷是所有项目共用的同一份 pi/herdr 版本；某个项目要锁旧版时给它单独挂项目级工具卷。
- 宿主没有 `~/.gitconfig` 时删掉 compose.yaml 里对应的那行只读挂载。
- 不要从某个项目的集成终端里启动 VS Code（`code <别的目录>`）：`ZDOTDIR` 会被继承进 VS Code 进程，之后所有窗口的终端都加载那个项目的 `.agent/zsh`（表现是串项目、报旧脚手架错误）。彻底退出 VS Code 后从 Dock/Finder 重开即可。
