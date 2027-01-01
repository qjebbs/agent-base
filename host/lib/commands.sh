# 子命令实现：init / up / zsh / down / update-tools。
# 前置条件：已 source common.sh config.sh image.sh container.sh scaffold.sh，且 base_dir 已设置。

# init [目录]：程序部分强制覆盖 + 用户配置缺失则生成（不依赖 docker）
cmd_init() {
  local target="${1:-$PWD}"
  mkdir -p "$target"
  target="$(cd "$target" && pwd)"
  scaffold_program "$target"
  scaffold_config "$target"
}

# down：停止并删除容器（卷保留）
cmd_down() {
  load_project_config
  require_docker
  resolve_compose
  exec "${COMPOSE[@]}" down
}

# update-tools：只更新共享工具卷里的 pi / herdr，不重建镜像
cmd_update_tools() {
  load_project_config
  scaffold_program "$project_dir"
  require_docker
  resolve_compose
  init_docker_exec
  ensure_base_image
  ensure_shared_config
  container_running || "${COMPOSE[@]}" up -d
  "${DOCKER_EXEC[@]}" "$CONTAINER" bash /opt/pi-box/scripts/ensure-tools.sh
}

# 解析 up / zsh 共用旗标：结果写入 FORCE_BUILD / FORCE_INIT，剩余参数存入 REMAIN 数组
parse_stack_flags() {
  FORCE_BUILD=0
  FORCE_INIT=0
  REMAIN_COUNT=0
  REMAIN=()
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --build|--rebuild) FORCE_BUILD=1; shift ;;
      --init) FORCE_INIT=1; shift ;;
      *) break ;;
    esac
  done
  REMAIN_COUNT=$#
  if [ "$#" -gt 0 ]; then
    REMAIN=("$@")
  fi
}

# 确保整套就绪：程序脚手架刷新 → base 镜像 → 项目镜像/容器 → 共享工具 → 初始化 → herdr。
# 输入：FORCE_BUILD / FORCE_INIT（由 parse_stack_flags 设置）
ensure_stack() {
  local need_build=0 container_recreate=0

  load_project_config
  # 程序部分（.pi-box/setup、README.md）每次 up/zsh 都强制覆盖为当前 pi-box 的最新版；
  # 用户配置（.pi-box/docker/*）不动。
  scaffold_program "$project_dir"
  require_docker
  resolve_compose
  init_docker_exec

  ensure_base_image
  # compose 定义变化（内置 compose 升级 / compose.extra.yml / 项目 Dockerfile）：compose up -d 重建容器
  compose_files_changed && container_recreate=1
  if [ "$FORCE_BUILD" -eq 1 ] || [ "$BASE_CHANGED" -eq 1 ]; then need_build=1; fi
  if ! project_image_exists; then need_build=1; fi

  # 注：compose_files_changed 在容器不存在时返回 0，所以重建容器 = container_recreate 或 容器没在跑 或 镜像要重建
  if [ "$FORCE_BUILD" -eq 0 ] && [ "$BASE_CHANGED" -eq 0 ] && [ "$need_build" -eq 0 ] \
     && [ "$container_recreate" -eq 0 ] && container_running; then
    :
  else
    ensure_shared_config
    if [ "$need_build" -eq 1 ]; then
      "${COMPOSE[@]}" up -d --build
    else
      "${COMPOSE[@]}" up -d
    fi
  fi

  ensure_tools_in_container
  ensure_initialized "$FORCE_INIT"
  wait_herdr_ready
}

# up [--build|--rebuild] [--init]：只确保容器就绪（镜像/容器/初始化/工具），不进入容器；给脚本/CI 用
cmd_up() {
  parse_stack_flags ${1+"$@"}
  ensure_stack
}

# zsh [命令...]：确保就绪后进容器；默认交互 zsh，给命令则 zsh -lc。
# 不接受 up 的旗标——要重建/重跑初始化请显式 `pibox up --build && pibox zsh`。
cmd_zsh() {
  FORCE_BUILD=0
  FORCE_INIT=0
  ensure_stack
  exec_container ${1+"$@"}
}
