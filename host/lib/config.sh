# 项目配置与前置检查：读取 .pi-box/project.env、导出 compose 需要的变量、定位 compose 命令。
# 结果通过全局变量暴露给其它 lib：project_dir / PROJECT / CONTAINER / COMPOSE_PROJECT /
# PROJECT_IMAGE / BASE_IMAGE / REPO / COMPOSE_FILE / COMPOSE_EXTRA_FILE / SHARED_CONFIG_DIR / COMPOSE（数组）。

load_project_config() {
  project_dir="${PI_BOX_PROJECT_DIR:-$PWD}"
  project_dir="$(cd "$project_dir" && pwd)"
  SHARED_CONFIG_DIR="$HOME/.pi-box-shared"
  ensure_shared_config
  # 全局共享 env 先加载，项目 project.env 后加载（同名变量项目优先）
  if [ -f "$SHARED_CONFIG_DIR/env" ]; then
    . "$SHARED_CONFIG_DIR/env"
  fi
  # 共享工具卷是跨项目统一的：记住全局值，project.env 不能覆盖 PI_VERSION / HERDR_VERSION
  local _pi_ver _herdr_ver _pi_ver_set=0 _herdr_ver_set=0
  if [ -n "${PI_VERSION+x}" ]; then _pi_ver="$PI_VERSION"; _pi_ver_set=1; fi
  if [ -n "${HERDR_VERSION+x}" ]; then _herdr_ver="$HERDR_VERSION"; _herdr_ver_set=1; fi
  local project_env="$project_dir/.pi-box/project.env"
  if [ -f "$project_env" ]; then
    . "$project_env"
  fi
  if [ "$_pi_ver_set" = 1 ]; then PI_VERSION="$_pi_ver"; else unset PI_VERSION; fi
  if [ "$_herdr_ver_set" = 1 ]; then HERDR_VERSION="$_herdr_ver"; else unset HERDR_VERSION; fi
  PROJECT="${PROJECT:-$(basename "$project_dir")}"
  CONTAINER="${CONTAINER:-${PROJECT}-pi}"
  COMPOSE_PROJECT="${PROJECT}-pi"
  PROJECT_IMAGE="${PROJECT}-dev:latest"
  BASE_IMAGE="${BASE_IMAGE:-pi-box:1}"
  REPO="/workspaces/${PROJECT}"
  # 内置 compose（随 pi-box 升级，勿改项目内副本）+ 可选的项目扩展 compose.extra.yml
  COMPOSE_FILE="$base_dir/host/compose/compose.yaml"
  COMPOSE_EXTRA_FILE="$project_dir/.pi-box/compose.extra.yml"
  export PROJECT CONTAINER COMPOSE_PROJECT BASE_IMAGE REPO PROJECT_DIR="$project_dir"
  export TZ="${TZ:-}"
  export PI_BOX_PROJECT_DIR="$project_dir"
  # 自动停机/轮询调优变量：在 .pi-box/project.env 里写也能生效
  # （reaper 是 nohup 子进程，靠环境变量继承，必须 export）
  [ -z "${PI_BOX_AUTO_STOP+x}" ] || export PI_BOX_AUTO_STOP
  [ -z "${PI_BOX_IDLE_STOP+x}" ] || export PI_BOX_IDLE_STOP
  [ -z "${PI_BOX_LEASE_POLL+x}" ] || export PI_BOX_LEASE_POLL
  [ -z "${PI_BOX_PI_POLL+x}" ] || export PI_BOX_PI_POLL
  [ -z "${PI_BOX_RUN_DIR+x}" ] || export PI_BOX_RUN_DIR
  # 共享工具版本：可在 ~/.pi-box-shared/env 或 .pi-box/project.env 覆盖 versions.env 默认值
  [ -z "${PI_VERSION+x}" ] || export PI_VERSION
  [ -z "${HERDR_VERSION+x}" ] || export HERDR_VERSION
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

# 宿主共享配置目录兜底：建目录，并在缺失时生成待编辑的全局模板
# （env：全局环境变量；pi-plugins.conf：跨项目全局插件清单）。已存在不覆盖。
ensure_shared_config() {
  if [ -z "${SHARED_CONFIG_DIR:-}" ]; then
    SHARED_CONFIG_DIR="$HOME/.pi-box-shared"
  fi
  mkdir -p "$SHARED_CONFIG_DIR" || return 0
  local f src created=""
  for f in env pi-plugins.conf; do
    [ -e "$SHARED_CONFIG_DIR/$f" ] && continue
    src="$base_dir/templates/shared/$f"
    [ -f "$src" ] || continue
    if cp "$src" "$SHARED_CONFIG_DIR/$f" 2>/dev/null; then
      created="${created} $f"
    fi
  done
  if [ -n "$created" ]; then
    printf '提示：已在 %s 生成%s（按需编辑；留空即不使用）。\n' \
      "$SHARED_CONFIG_DIR" "$created" >&2
  fi
  chmod u+rw "$SHARED_CONFIG_DIR/env" "$SHARED_CONFIG_DIR/pi-plugins.conf" 2>/dev/null || true
  return 0
}
