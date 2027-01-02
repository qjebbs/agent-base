# pi-box

**快速为开发项目配置隔离的 pi 开发容器。**

一条命令给项目配好一个跑着 pi（AI 编码 agent）的开发容器，隔离在项目自己的容器与卷里：

- **不绑定 VS Code dev container**：不需要 `devcontainer.json`，不依赖 VS Code / Docker 扩展；只用 docker compose + 一个宿主 CLI。
- **省内存**：容器按需运行（`pibox zsh` / `pi` / `herdr` 时自动拉起，最后一个会话退出后自动停）；常驻的只有 herdr server 与共享工具；pi 是懒启动的（不干活时不占着进程），工具二进制跨项目共享一卷（`pi-box-tools`）而不是每个容器装一份。
- **编辑器无关**：VS Code / Cursor / Zed / Neovim / 纯终端都行——有个 zsh + docker 的终端就够。
- **AI 帮你配环境**：初始化后进 pi 环境，让它读仓库、按项目语言依赖写 `.pi-box/Dockerfile`。
- **按项目隔离**：每个项目一个容器 + 一个项目卷（`<PROJECT>-user-data`：pi 会话/插件/ssh/history），互不干扰；模型配置（`~/.pi-box-shared`）与工具卷跨项目共享。

## 快速开始（新项目）

1. **一次性装 pi-box**（只需做一次）

   ```sh
   git clone https://github.com/qjebbs/pi-box.git ~/.pi-box
   # ~/.zshrc 里加一行（之后得到 pibox / zsh / pi / herdr 命令）
   echo 'source ~/.pi-box/host/shell' >> ~/.zshrc && exec zsh
   ```

2. **在项目根初始化**

   ```sh
   cd <你的项目>
   pibox init
   ```
   会生成 `.pi-box/` 脚手架（`setup`、`{Dockerfile,compose.extra.yml,project.env,...}`），随项目仓库提交。

3. **进 pi 环境，让 AI 帮你写 Dockerfile**

   ```sh
   pibox zsh          # 进容器 zsh；里面就是 pi 环境（也可以直接 `pi` 开 pi 会话）
   ```
   在 pi 里让 AI 读仓库、按项目技术栈改 `.pi-box/Dockerfile`（语言版本、系统包、依赖安装等），例如：

   > 看下这个仓库，帮我把 `.pi-box/Dockerfile` 补成本项目该有的开发环境（语言/版本/系统包），并写好 `.pi-box/post-create.sh` 的依赖同步；改完告诉我怎么重建。

4. **重建并进入**

   ```sh
   pibox up --build && pibox zsh
   ```

之后日常就是 `pibox zsh`（进容器）、`pi`（开 pi 会话）、`herdr`（attach herdr）；环境没变时不会重建容器。

> 新同事：clone 项目后先跑 `.pi-box/setup`（本机没有 pi-box 时按 `PI_BOX_URL` 自动 clone 到 `~/.pi-box`），
> 再按提示在 `~/.zshrc` 里 `source ~/.pi-box/host/shell`（一次性），之后用 `pibox zsh`。

## 命令

```sh
pibox init [目录]                      生成项目脚手架（.pi-box/）
pibox up [--build|--init]              只确保容器就绪（镜像/容器/初始化/共享工具），不进入；脚本/CI 用
pibox zsh [命令...]                    确保就绪后进容器：默认交互 zsh，给命令则 zsh -lc
pibox up --build && pibox zsh          重建 base（变更时）/项目镜像后进入
pibox down                             停止并删除容器（命名卷保留）
pibox update-tools                     按 versions.env 更新共享工具卷里的 pi / herdr
```

`pibox zsh` 不接受 `--build`/`--init` 旗标——要重建或重跑初始化请显式 `pibox up --build && pibox zsh`。

> **按需运行 / 自动停机**：容器在跑时必有一个配套的宿主 reaper（`pibox __reap`，每项目至多一个），
> 停机判断只由它做：`pibox zsh`（含宿主 `zsh`/`pi`/`herdr`）进入容器期间会登记会话租约；
> 没有宿主会话、herdr 里也没有运行中的 pi 时 `compose stop` 停容器（容器 `restart: "no"`，不会自己爬起来；
> 租约本地轮询默认 0.5s，herdr pi 检查默认 2s，所以体感上就是退出即停）。
> 如果 herdr 里还有后台 pi 在跑，则保持容器运行，等这些 pi 全部退出后再停。
> `pibox up` / `pibox update-tools` 工作期间临时持有租约，结束后无会话无 pi 也会自动停（下次进入自动重新拉起）。
> 需要停顿缓冲/常驻：`PI_BOX_IDLE_STOP=<秒>`（默认 0 立即停）给所有场景加统一空闲宽限，
> `PI_BOX_AUTO_STOP=0` 关闭自动停机（CI 等需长时间常驻时用）；
> 轮询开销：有会话租约时只扫本地租约文件（纯 bash 内建，无 docker 调用，基本不占 CPU）；
> 无租约时才按间隔调 docker 查 herdr pi（默认 2s）。容器停掉后 reaper 自动退出，不耗后台资源。
> 轮询间隔可调：`PI_BOX_LEASE_POLL`（默认 0.5s）、`PI_BOX_PI_POLL`（整数秒，默认 2）。
> 配置位置：项目级写在 `.pi-box/project.env`（推荐，`load_project_config` 会 export 给 reaper，例：`PI_BOX_PI_POLL=5`）、
> 全局写在宿主 `~/.zshrc`/`~/.bashrc` 里 `export`，或单次命令前缀 `PI_BOX_AUTO_STOP=0 pibox zsh`。

宿主 shell 函数（`source ~/.pi-box/host/shell` 后可用）：

- `pibox ...` → 上面的 CLI（按当前目录向上找项目根）
- `zsh` → 等价 `pibox zsh`（进容器 zsh）
- `pi [参数...]` → 在容器里开 pi（`pibox zsh pi ...`）
- `herdr` → 准备 herdr pane 里的 pi 后 attach

## 项目内的 `.pi-box/`

| 类别 | 文件 | 升级策略 |
|---|---|---|
| **程序部分**（pi-box 维护，勿改） | `.pi-box/setup` `README.md` | **强制升级**：`pibox init` / `pibox up` / `pibox zsh` 每次覆盖为 pi-box 当前版本 |
| **用户配置**（项目自有，随便改） | `.pi-box/{Dockerfile,compose.extra.yml,project.env,pi-plugins.conf,post-create.sh,ready.sh}` | **不覆盖**：已存在保留，仅缺失时生成模板 |

- `.pi-box/setup`：一次性自举入口（备好 `~/.pi-box`、打印下一步；不启动容器）。
- `.pi-box/Dockerfile`：`FROM ${BASE_IMAGE}`（pi-box 基础镜像）之上加本项目语言工具链。
- `.pi-box/compose.extra.yml`：项目级 compose 扩展（通常只加一两个挂载/环境变量/端口）；容器定义本身内置在 pi-box 的 `host/compose/compose.yaml`，随 pi-box 升级，pibox 调 compose 时用两个 `-f` 组合（extra 存在时）。
- 内置 compose 会带容器 label `pi-box.compose-rev`（内置 compose + extra + Dockerfile 的指纹）：升级 pi-box 改了内置 compose、或改了 extra 后，下次 `pibox up`/`pibox zsh` 自动 `compose up -d` 重建容器（不用手动 `--build`）。
- `.pi-box/project.env`：`PROJECT`（容器名 `<PROJECT>-pi`、项目卷 `<PROJECT>-user-data`）、`PI_BOX_URL`、`PI_BOX_HOME` 等。
- `.pi-box/post-create.sh` / `ready.sh`：容器初始化钩子 / 就绪判据。
- `.pi-box/pi-plugins.conf`：本项目自选的 pi 插件（与全局清单 `~/.pi-box-shared/pi-plugins.conf` 取并集）。
- 跨项目全局配置在宿主 `~/.pi-box-shared/`：`pi-plugins.conf`（全局 pi 插件清单）、`env`（全局环境变量，如 `OMLX_BASE_URL` / `TZ`）、`auth.json` / `models.json` 等模型配置；`pibox init` / `pibox up` 在缺失时自动生成待编辑模板（pi-box 不预置任何插件）。
- 可选（自建）：`.pi-box/zshrc`（容器内 zsh 会 source 它）、`.pi-box/completions.zsh`（项目补全）。

## 它是怎么跑的

- **宿主**：`~/.zshrc` 里 `source ~/.pi-box/host/shell` → 得到 `pibox` / `zsh` / `pi` / `herdr`；`pibox init` 给项目落 `.pi-box/` 脚手架；`pibox up`/`pibox zsh` 用 docker compose 起容器（内置 `host/compose/compose.yaml` + 可选项目 `.pi-box/compose.extra.yml` 两个 `-f` 组合；镜像构建链：`pi-box:1` 基础镜像 → `<PROJECT>-dev:latest` 项目镜像，base 的 Dockerfile 变了才重建）。
- **卷**：项目卷 `<PROJECT>-user-data`（pi 会话/插件/ssh/history，按项目隔离）；共享工具卷 `pi-box-tools`（pi / herdr 二进制）；宿主 `~/.pi-box-shared`（auth/models 等模型配置、全局插件清单 `pi-plugins.conf`、全局环境变量 `env`，所有项目共用）。
- **容器入口**（`scripts/entrypoint.sh`，容器主进程）：确保共享工具 → 起 herdr server → 看护循环（herdr 挂了重启；工具装不上周期重试；永不退出）。pi 懒启动：需要时（`herdr` attach 前、`pi` 命令）才在 herdr pane 里起 pi。
- **shell 配置**：容器内 `~/.zshrc` 由 `scripts/init-user-data.sh` 生成（history + 提示符/别名/插件 + 可选项目 `.pi-box/zshrc` / `.pi-box/completions.zsh`），不使用 `ZDOTDIR`；宿主终端用你自己的 `~/.zshrc`。
- **插件**：pi-box 不预置任何插件。跨项目全局清单在宿主 `~/.pi-box-shared/pi-plugins.conf`，项目清单在 `.pi-box/pi-plugins.conf`，两者取并集；容器初始化时同步（装了但不在并集里的会移除）。两个文件缺失时由 `pibox init` / `pibox up` 自动生成纯注释模板。
- **全局环境变量**：宿主 `~/.pi-box-shared/env`（shell 兼容的 `KEY=VALUE`，如 `OMLX_BASE_URL`、`TZ`、`PI_BOX_AUTO_STOP` / `PI_BOX_IDLE_STOP` / `PI_BOX_LEASE_POLL` / `PI_BOX_PI_POLL`、`PI_VERSION` / `HERDR_VERSION`），宿主 CLI 与容器均会读取（同名变量项目 `.pi-box/project.env` 优先；`PI_VERSION` / `HERDR_VERSION` 例外，共享工具卷跨项目统一，只能全局配置）；容器侧经 compose `env_file` 注入，改完需 `pibox down && pibox up` 重建容器才进入主进程环境（交互 zsh 会重新 source）。其中 `PI_VERSION` / `HERDR_VERSION` 可覆盖 `versions.env` 默认值，宿主会直接传给容器内工具脚本，改完跑 `pibox update-tools` 即生效。
- **工具升级**：改 `versions.env`（全局默认）或 `~/.pi-box-shared/env` 里的 `PI_VERSION` / `HERDR_VERSION`（全局覆盖，项目 `project.env` 不能改）→ 任一项目跑一次 `pibox up`（或 `pibox update-tools`）即更新共享工具卷，不用重建镜像。

## 目录内容

- `image/Dockerfile` → 基础镜像 `pi-box:1`（Node + 系统 CLI + 用户 `pi` + zsh），只在基础系统变更时重建。
- `scripts/` → 容器侧通用脚本，运行时只读挂载到容器 `/opt/pi-box/scripts`：`entrypoint.sh`、`ensure-pi.sh`、`ensure-tools.sh`、`init-user-data.sh`、`sync-pi-plugins.sh`、`post-create.sh`、`zsh-history.zsh`、`zsh-interactive.zsh`；`scripts/lib/common.sh`（宿主与容器共用，`sha256_of` 等）、`scripts/lib/herdr.sh`（herdr server 检测/拉起）。
- `host/pibox` → 宿主 CLI 薄分发器；逻辑在 `host/lib/`：`common.sh`（公共函数）、`config.sh`（项目配置/前置检查/compose 定位）、`image.sh`（base 镜像构建链）、`container.sh`（exec/工具升级/就绪检查/herdr/进容器）、`scaffold.sh`（程序部分与用户配置脚手架）、`commands.sh`（`init`/`up`/`zsh`/`down`/`update-tools` 实现）。
- `host/compose/compose.yaml` → 内置的项目容器定义（所有项目共用、随 pi-box 升级；项目自定义写 `.pi-box/compose.extra.yml`）。
- `host/shell` → 宿主 shell 函数（`pibox` / `zsh` / `pi` / `herdr`，按当前目录找项目）。
- `templates/project/` → `pibox init` 复制的项目脚手架。
- `templates/shared/` → `pibox init` / `up` 在 `~/.pi-box-shared/` 下缺失时生成的全局模板（`env`、`pi-plugins.conf`）。
- `versions.env` → 共享工具卷里 pi / herdr 的默认目标版本（可用全局 `~/.pi-box-shared/env` 的 `PI_VERSION` / `HERDR_VERSION` 覆盖；项目级不可改）。
- `tests/` → 测试套件（见下）。

## 支持范围

| 维度 | 支持 | 不支持 |
|---|---|---|
| 宿主系统 | Linux、macOS（Intel / Apple Silicon） | Windows |
| 宿主 shell | zsh / bash（在 `~/.zshrc` 或 `~/.bashrc` 里 `source ~/.pi-box/host/shell`） | fish 等（需自行适配） |
| 容器内 | Debian + bash 5 + zsh | — |

- 宿主依赖：`docker`（含 `docker compose` 或 `docker-compose`）、`git`、`shasum` 或 `sha256sum`（必有其一）。容器内依赖 `jq` / `curl` / `npm`（基础镜像已包含）。

## 测试

- 跑全部：`bash tests/run.sh`；按文件名子串过滤：`bash tests/run.sh cli`。
- 用例：
  - `test-cli.sh`：`pibox init` 脚手架（含全局 `~/.pi-box-shared/{env,pi-plugins.conf}` 模板）、程序部分强制刷新 / 用户配置保留
  - `test-host-shell.sh`：项目根识别（`.pi-box/setup` / `.pi-box/project.env`）、bash + zsh、`pibox` 函数
  - `test-bootstrap.sh`：`.pi-box/setup` 的定位优先级、自举 clone（本地 git 仓库模拟远端）、只自举不进容器
  - `test-container-scripts.sh`：`sha256_of`、`ensure-tools --check`、`sync-pi-plugins` 全局+项目清单合并与增删语义、`init-user-data` 链接/`--force` 迁移、容器 `~/.zshrc` source 全局 env 与项目级配置
  - `test-host-lifecycle.sh`：假 docker 验证 `up` / `zsh` / `down` / `update-tools` 调用编排与缓存判断（含内置 compose + compose.extra.yml 双 `-f`）
  - `test-auto-stop.sh`：假 docker 验证会话租约、最后一个会话退出停容器、并发会话、herdr 后台 pi 保活与空闲阈值、残留租约清理
  - `test-entrypoint.sh`：入口看护循环（保活 herdr、pi 懒启动不自动开、工具安装失败重试且不退出容器）
- 设计：纯 bash（兼容 macOS 自带 bash 3.2）；每个用例用 `mktemp` 沙箱 + 假 HOME / 假 docker / 假 pi，不碰真实环境和 docker；缺 `git` / `jq` / `zsh` 时相关断言自动跳过（退出码 77）。

## 注意事项

- **生命周期**：容器按需运行——`pibox zsh`/`pi`/`herdr` 在容器没跑时自动 `compose up -d`；容器主进程是 `scripts/entrypoint.sh` 的看护循环（只保活 herdr server 与共享工具，收到 SIGTERM 尽快退出）。宿主侧不变量：容器在跑 ⇒ 有配套 reaper（`pibox __reap`），所有停机判断都在它里面：没有宿主会话、herdr 里也没有运行中的 pi（后台 agent）时 `compose stop`（默认空闲 `PI_BOX_IDLE_STOP=0` 即停；轮询：租约 0.5s / herdr pi 2s）；`pibox up` / `pibox update-tools` 工作期间临时持有租约，结束后同样由 reaper 收尾（CI 等需常驻设 `PI_BOX_AUTO_STOP=0`）。**pi 懒启动**：容器启动不开 pi，按需时再起——宿主 `herdr` 命令 attach 前会自动 `ensure-pi`（保证 pane 里有 pi），`pi` 命令直接开 pi。
- **自动停机的代价**：停止容器会杀掉容器内所有后台进程（dev server、数据库等），herdr server 与 pane 布局/滚动回显也会丢（pi 会话数据在项目卷里，重新进入后可 resume），下次进入需要重新拉容器（几秒）。要保留后台任务或需要常驻，设 `PI_BOX_AUTO_STOP=0` 或调大 `PI_BOX_IDLE_STOP`。
- 项目 Dockerfile 保持 `FROM ${BASE_IMAGE}`、继承 `USER pi`；覆盖入口或用户会破坏容器入口常驻的 herdr。
- 升级 pi/herdr 后，正在运行的 pi 进程退出重进即可；herdr server 由容器入口看护，退出后会被自动重启。
- 共享工具卷是所有项目共用的同一份 pi/herdr 版本；某个项目要锁旧版时给它单独挂项目级工具卷。
- 宿主没有 `~/.gitconfig` 时内置只读挂载会建出一个目录，一般无害，可忽略。
- **插件清单迁移**：旧版 `scripts/pi-plugins.conf`（工具内置基础清单）已移除——pi-box 不再预置任何插件。
  原来基础清单里的插件（如 `pi-zh-cn` / `pi-context-view` / `pi-omlx`）请按需写到宿主 `~/.pi-box-shared/pi-plugins.conf`；
  原来的 `OMLX_BASE_URL`（及其他全局环境变量）写到 `~/.pi-box-shared/env`。两个文件缺失时 `pibox init` / `pibox up` 会自动生成模板。
- **旧项目的 `.pi-box/compose.yaml` 已废弃**：内置化后 pibox 不再读取它（存在会直接报错提示），请把其中的自定义内容（通常只是挂载）挪到 `.pi-box/compose.extra.yml` 后删除。内置 compose 升级后新增的卷/环境变量会自动生效，无需同步。
- **从旧版（原名 `agent-base` / `.agent/` 等）迁移**：
  1. 宿主仓库：`git clone https://github.com/qjebbs/pi-box.git ~/.pi-box`（旧的 `~/.agent-base` 可删）；
     `~/.zshrc` 里改为 `source ~/.pi-box/host/shell`。
  2. 宿主共享目录：`mv ~/.agent-shared ~/.pi-box-shared`（不迁就会新建空目录，需重新登录 pi）。
  3. 项目内：`git mv .agent .pi-box`（或删掉 `.agent/` 后重跑 `pibox init`，再按旧内容改 `Dockerfile` 等）。
  4. 共享工具卷改名 `pi-box-tools`：首次会自动重新下载安装 pi/herdr（旧 `agent-tools` 确认不需要后 `docker volume rm agent-tools`）。
     想复用旧卷内容（docker 不支持重命名卷，只能新建 + 复制）：
     ```sh
     docker volume create pi-box-tools
     docker run --rm -v agent-tools:/from:ro -v pi-box-tools:/to <任意带 cp 的镜像> sh -c 'cp -a /from/. /to/'
     docker volume rm agent-tools
     ```
  5. 项目数据卷（`<PROJECT>-user-data`）：卷名只跟 `project.env` 的 `PROJECT` 走，其它项目（如 `diting-user-data`）不受影响；
     若项目改了 `PROJECT`（本仓库自身从 `agent-base` 改成 `pi-box`），旧卷里的会话/插件/ssh/history 可用同样方式搬过去：
     ```sh
     docker volume create pi-box-user-data
     docker run --rm -v agent-base-user-data:/from:ro -v pi-box-user-data:/to <任意带 cp 的镜像> sh -c 'cp -a /from/. /to/ && chown -R 1000:1000 /to'
     docker volume rm agent-base-user-data
     ```
  6. 环境变量/标记：`AGENT_*` → `PI_BOX_*`；`~/.agent-init-done` → `~/.pi-box-init-done`（容器内重新生成）。
