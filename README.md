# agent-base

**开发容器基底：Node 基础镜像 + 常用 CLI 的共享基座，项目在它之上 `FROM` 叠加并复用同一套宿主入口与容器运行时。**

## 用法

**宿主一次性准备**
- 把本仓库 clone 到 `~/.agent-base`（默认位置；放别处时在项目 `.agent/docker/project.env` 里用 `AGENT_BASE_HOME` 覆盖）。
- 在宿主 `~/.zshrc` 加一行 `source ~/.agent-base/host/shell` → 得到 `agent` / `zsh` / `pi` / `herdr`（按当前目录向上找项目，多项目通用）。
- 宿主存在 `~/.gitconfig`（只读挂入容器，沿用提交者身份）。

**新项目接入**
- 在项目根跑 `agent init` → 生成 `.agent/` 脚手架，分两类：**程序部分**（agent-base 维护，强制升级）、**用户配置**（项目自有，不覆盖）。详见 `.agent/README.md`。
- 改 `.agent/docker/project.env` → 填 `PROJECT`（决定容器名 `<PROJECT>-pi`、卷名、容器内路径 `/workspaces/<PROJECT>`）与 `AGENT_BASE_URL`（默认已是 `https://github.com/qjebbs/agent-base.git`）；语言卷在 `.agent/docker/compose.yaml` 里声明，由 compose 按项目隔离创建。
- 改 `.agent/docker/Dockerfile` → 在 `FROM agent-base` 之上装本项目语言工具链；装系统包时切 `USER root`，装完切回 `USER pi`。
- 改 `.agent/docker/post-create.sh` → 同步语言依赖（失败不写完成标记）；改 `.agent/docker/ready.sh` → 写就绪判据。
- 跑 `agent up --build && agent zsh` → 构建 base（缺失/变更时）与项目镜像并启动容器并进入。
- `.agent/` **应随项目仓库提交**；其中 `.agent/README.md` 是给同事看的上手说明。
  （agent-base 本仓库例外：启动它自己的开发容器所用的 `.agent/` 由 `agent init` 生成、已在 `.gitignore` 里，不入库。）

**脚手架两类文件（升级策略）**
- **程序部分**（agent-base 维护，勿改）：`.agent/setup`（一次性自举：备好 agent-base 后打印下一步，不进容器；内含定位/克隆逻辑）、`.agent/README.md`。
  `agent init` **和** `agent up`/`agent zsh` 都会将其强制覆盖为当前 agent-base 的最新版——所以升级 agent-base（`git -C ~/.agent-base pull`）后再跑一次 `agent zsh`，程序部分自动换代。
- **用户配置**（项目自有，随便改）：`.agent/docker/{Dockerfile,compose.yaml,project.env,pi-plugins.conf,post-create.sh,ready.sh}`。已存在就保留，仅缺失时生成模板。

**新同事上手**
- clone 项目仓库 → 跑 `.agent/setup`：备好 agent-base（缺失时按 `AGENT_BASE_URL` 自动 clone 到 `~/.agent-base`）并报成功，不启动容器；按提示在 `~/.zshrc` 里 `source ~/.agent-base/host/shell`（一次性），之后在项目里用 `agent zsh` / `agent up`（或 `pi` / `herdr`）。

**项目内入口**
- `agent up` → 只确保容器就绪（镜像/容器/初始化/共享工具），**不进入**；给脚本/CI 用。
- `agent zsh` → 确保就绪后进容器 zsh（容器在跑就直接进，不重建、不重跑初始化）。
- `agent zsh <命令>` → 在容器里执行一条命令后退出（如 `agent zsh make check`）。
- `agent up --build && agent zsh` → 重建 base（已变更时）与项目镜像、重建容器后进入（`zsh` 不接受 `--build`/`--init` 旗标）。
- `agent up --init && agent zsh` → 强制重跑初始化（`post-create.sh`）后进入。
- `agent down` → 停止并删除容器（命名卷保留）。
- `agent update-tools` → 只更新共享工具卷里的 pi / herdr。

**容器 shell 配置**
- 容器内 `~/.zshrc` 由 `scripts/init-user-data.sh` 生成：history（`zsh-history.zsh`）+ 交互（`zsh-interactive.zsh`：提示符/别名/插件）+ 可选的项目级配置（存在才 source：`<项目>/.agent/zshrc`、`<项目>/.agent/completions.zsh`）。
- 不覆写 shell 的启动配置目录：宿主终端天然读用户自己的 `~/.zshrc`（项目不提供宿主级 shell 配置），容器终端读容器 `~/.zshrc`；宿主命令用你 `~/.zshrc` 里 source 的 `host/shell` 得到 `agent`/`zsh`/`pi`/`herdr` 函数。

**工具升级（不重建镜像）**
- 改 `versions.env` 的 `PI_VERSION` / `HERDR_VERSION` → 任一项目跑一次 `agent up`（自动把新版装进共享工具卷），或在项目里跑 `agent update-tools`。
- 已经运行的 pi 进程退出重进即换新版；新起的进程立即用新版。

**共享模型配置**
- 宿主 `~/.agent-shared/` 挂进每个容器 → `auth.json`、`models.json`、`vision.json` 在容器内软链到共享目录，所有项目共用一份（`pi auth login` 改一次全项目生效）。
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

| 维度 | 支持 | 不支持 |
|---|---|---|
| 宿主系统 | Linux、macOS（Intel / Apple Silicon） | Windows（含 WSL 外的原生环境） |
| 宿主 shell | zsh / bash（`~/.zshrc` 或 `~/.bashrc` 里 `source ~/.agent-base/host/shell`） | fish 等（需自行适配） |
| 容器内 | Debian + bash 5 + zsh | — |

- 宿主依赖：`docker`（含 `docker compose` 或 `docker-compose`）、`git`、`shasum` 或 `sha256sum`（必有其一）。容器内依赖 `jq` / `curl` / `npm`（base 镜像已包含）。
- 宿主脚本用 bash（兼容 macOS 自带 bash 3.2：不用 `declare -A`/`mapfile`/`${v,,}` 等 4+ 特性）。

## 测试

- 跑全部：`bash tests/run.sh`；按文件名子串过滤：`bash tests/run.sh cli`。
- 用例：
  - `test-cli.sh`：`agent init` 脚手架、程序部分强制刷新 / 用户配置保留
  - `test-host-shell.sh`：项目根识别（`project.env` / `.agent/setup`）、bash + zsh、`agent` 函数
  - `test-bootstrap.sh`：`.agent/setup` 的 agent-base 定位优先级、自举 clone（本地 git 仓库模拟远端）、只自举不进容器
  - `test-container-scripts.sh`：`sha256_of`、`ensure-tools --check`、`sync-pi-plugins` 增删语义、`init-user-data` 链接/`--force` 迁移、容器 `~/.zshrc` source 项目级配置
  - `test-host-lifecycle.sh`：假 docker 验证 `up` / `down` / `update-tools` 调用编排与缓存判断
  - `test-entrypoint.sh`：入口看护循环（保活 herdr、pi 懒启动不自动开、工具安装失败重试且不退出容器）
- 设计：纯 bash（兼容 macOS 自带 bash 3.2）；每个用例用 `mktemp` 沙箱 + 假 HOME / 假 docker / 假 pi，不碰真实环境和 docker；缺 `git` / `jq` / `zsh` 时相关断言自动跳过（退出码 77）。

## 注意事项

- **生命周期**：容器主进程是 `scripts/entrypoint.sh` 的看护循环（永不退出）——它只保活 **herdr server** 与共享工具（`pi` 退出不会让容器退出）。**pi 懒启动**：容器启动不开 pi，按需时再起——宿主 `herdr` 命令 attach 前会自动 `ensure-pi`（保证 pane 里有 pi），`pi` 命令直接开 pi。容器若被停止/重建，compose 的 `restart: unless-stopped` 会拉起。
- 项目 Dockerfile 保持 `FROM ${BASE_IMAGE}`、继承 `USER pi`；覆盖入口或用户会破坏容器入口常驻的 herdr。
- 升级 pi/herdr 后，正在运行的 pi 进程退出重进即可；herdr server 由容器入口看护，退出后会被自动重启。
- 共享工具卷是所有项目共用的同一份 pi/herdr 版本；某个项目要锁旧版时给它单独挂项目级工具卷。
- 宿主没有 `~/.gitconfig` 时删掉 compose.yaml 里对应的那行只读挂载。
