# 项目配置与前置检查：读取 .pi-box/project.env、导出 compose 需要的变量、定位 compose 命令。
# 结果通过全局变量暴露给其它 lib：project_dir / PROJECT / CONTAINER / COMPOSE_PROJECT /
# PROJECT_IMAGE / BASE_IMAGE / REPO / COMPOSE_FILE / COMPOSE_EXTRA_FILE / SHARED_CONFIG_DIR / COMPOSE（数组）。

load_project_config() {
  project_dir="${PI_BOX_PROJECT_DIR:-$PWD}"
  project_dir="$(cd "$project_dir" && pwd)"
  local project_env="$project_dir/.pi-box/project.env"
  if [ -f "$project_env" ]; then
    . "$project_env"
  fi

  PROJECT="${PROJECT:-$(basename "$project_dir")}"
  CONTAINER="${CONTAINER:-${PROJECT}-pi}"
  COMPOSE_PROJECT="${PROJECT}-pi"
  PROJECT_IMAGE="${PROJECT}-dev:latest"
  BASE_IMAGE="${BASE_IMAGE:-pi-box:1}"
  REPO="/workspaces/${PROJECT}"
  # 内置 compose（随 pi-box 升级，勿改项目内副本）+ 可选的项目扩展 compose.extra.yml
  COMPOSE_FILE="$base_dir/host/compose/compose.yaml"
  COMPOSE_EXTRA_FILE="$project_dir/.pi-box/compose.extra.yml"
  SHARED_CONFIG_DIR="$HOME/.pi-box-shared"
  export PROJECT CONTAINER COMPOSE_PROJECT BASE_IMAGE REPO PROJECT_DIR="$project_dir"
  export OMLX_BASE_URL="${OMLX_BASE_URL:-}"
  export TZ="${TZ:-}"
  export PI_BOX_PROJECT_DIR="$project_dir"
  # 自动停机/轮询调优变量：在 .pi-box/project.env 里写也能生效
  # （reaper 是 nohup 子进程，靠环境变量继承，必须 export）
  [ -z "${PI_BOX_AUTO_STOP+x}" ] || export PI_BOX_AUTO_STOP
  [ -z "${PI_BOX_IDLE_STOP+x}" ] || export PI_BOX_IDLE_STOP
  [ -z "${PI_BOX_LEASE_POLL+x}" ] || export PI_BOX_LEASE_POLL
  [ -z "${PI_BOX_PI_POLL+x}" ] || export PI_BOX_PI_POLL
  [ -z "${PI_BOX_RUN_DIR+x}" ] || export PI_BOX_RUN_DIR
  # compose 定义指纹（image.sh 的 project_compose_rev），注入内置 compose 的 container label
  export PI_BOX_COMPOSE_REV="$(project_compose_rev 2>/dev/null || true)"
}

require_docker() {
  command -v docker >/dev/null 2>&1 || die "未找到 docker。请先安装并启动 Docker Desktop。"
  docker info >/dev/null 2>&1 || die "docker 守护进程未运行。请启动 Docker Desktop 后重试。"
  [ -f "$COMPOSE_FILE" ] || die "未找到内置 compose：${COMPOSE_FILE}（pi-box 仓库不完整）。"
  if [ -f "$project_dir/.pi-box/compose.yaml" ]; then
    die "$project_dir/.pi-box/compose.yaml 已废弃（内置化后不再读取，避免覆盖内置定义）；" \
        "请把项目自定义内容（通常只是一两个挂载）迁到 .pi-box/compose.extra.yml，然后删除 compose.yaml。"
  fi
}

resolve_compose() {
  local files=(-f "$COMPOSE_FILE")
  [ -f "$COMPOSE_EXTRA_FILE" ] && files+=(-f "$COMPOSE_EXTRA_FILE")
  if docker compose version >/dev/null 2>&1; then
    COMPOSE=(docker compose -p "$COMPOSE_PROJECT" "${files[@]}")
  elif command -v docker-compose >/dev/null 2>&1; then
    COMPOSE=(docker-compose -p "$COMPOSE_PROJECT" "${files[@]}")
  else
    die "未找到 docker compose（v2 插件或 v1 docker-compose 均可）。"
  fi
}

# 宿主共享配置目录兜底（命名卷由 compose 声明并创建，按项目隔离）
ensure_shared_config() {
  mkdir -p "$SHARED_CONFIG_DIR"
}
