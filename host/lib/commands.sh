# 子命令实现：init / up / zsh / down / update-tools。
# 前置条件：已 source common.sh config.sh image.sh container.sh scaffold.sh，且 base_dir 已设置。

# init [目录]：程序部分强制覆盖 + 用户配置缺失则生成（不依赖 docker）
cmd_init() {
  local target="${1:-$PWD}"
  mkdir -p "$target"
  target="$(cd "$target" && pwd)"
  ensure_shared_config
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
  # 工作期间临时持有会话租约，避免已有 reaper 把容器停掉
  session_begin
  container_running || "${COMPOSE[@]}" up -d
  reaper_ensure
  "${DOCKER_EXEC[@]}" "$CONTAINER" bash /opt/pi-box/scripts/ensure-tools.sh
  session_end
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
  # 用户配置（.pi-box/*）不动。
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
  # 容器已就绪：确保配套 reaper 存在（不变量：容器在跑 → 有 reaper；
  # 持有租约的 zsh 会话期间 reaper 不会停容器；up 结束释放临时租约后由 reaper 收尾）
  reaper_ensure
}

# up [--build|--rebuild] [--init]：只确保容器就绪（镜像/容器/初始化/工具），不进入容器；给脚本/CI 用。
# 工作期间临时持有会话租约；结束后由常驻 reaper 按「无租约 + 无 pi + 空闲 PI_BOX_IDLE_STOP」自动停。
cmd_up() {
  parse_stack_flags ${1+"$@"}
  load_project_config
  session_begin
  ensure_stack
  session_end
}

# __reap：常驻停机看护（与运行中的容器配套，每项目至多一个）。
# 唯一停机判断入口：
#   - 有会话租约（live > 0）：保持，空闲计时清零（本地文件检查，便宜）
#   - 无租约：节流检查 herdr 里是否还有 pi agent（默认每 PI_BOX_PI_POLL 秒一次）
#   - 都没有：空闲达到 PI_BOX_IDLE_STOP（默认 0）后 compose stop，然后退出。
# 环境变量：PI_BOX_LEASE_POLL（租约轮询，默认 0.5s）、PI_BOX_PI_POLL（pi 检查间隔，默认 2s）、
#           PI_BOX_IDLE_STOP（空闲阈值，默认 0s）。
cmd_reap() {
  local lease_poll="${PI_BOX_LEASE_POLL:-0.5}"
  local pi_poll="${PI_BOX_PI_POLL:-2}"
  local idle="${PI_BOX_IDLE_STOP:-0}"
  local idle_since="" last_check="" pi_active=0 live now elapsed

  load_project_config
  require_docker
  resolve_compose
  init_docker_exec
  session_paths
  PI_BOX_REAPER_PIDFILE="$SESSION_RUN_DIR/reaper.pid"
  trap 'reaper_cleanup_pidfile' EXIT

  while true; do
    # 热路径：只扫本地租约文件（纯 bash 内建，不调 docker、不 fork 子 shell）
    session_prune
    session_live_count
    live="$SESSION_LIVE_COUNT"
    if [ "$live" -gt 0 ]; then
      idle_since=""
      sleep "$lease_poll"
      continue
    fi
    # 无租约：docker 检查节流到每 PI_BOX_PI_POLL 秒一次（容器状态 + herdr 后台 pi）
    now=$SECONDS
    if [ -z "$last_check" ] || [ $((now - last_check)) -ge "$pi_poll" ] 2>/dev/null; then
      container_running || return 0
      if container_has_pi_agent; then pi_active=1; else pi_active=0; fi
      last_check="$now"
    fi
    if [ "$pi_active" -eq 1 ]; then
      idle_since=""
      sleep "$lease_poll"
      continue
    fi
    [ -n "$idle_since" ] || idle_since="$now"
    elapsed=$((now - idle_since))
    [ "$elapsed" -ge "$idle" ] && break
    sleep "$lease_poll"
  done

  # 停容器前在锁里再确认（防新会话刚登记就被停）
  session_lock
  session_prune
  session_live_count
  live="$SESSION_LIVE_COUNT"
  if [ "$live" -eq 0 ] && container_running && ! container_has_pi_agent; then
    "${COMPOSE[@]}" stop || true
  fi
  session_unlock
}

# zsh [命令...]：确保就绪后进容器；默认交互 zsh，给命令则 zsh -lc。
# 不接受 up 的旗标——要重建/重跑初始化请显式 `pibox up --build && pibox zsh`。
# 进入期间登记宿主会话租约；最后一个会话退出后自动停容器（除非 herdr 还有后台 pi）。
cmd_zsh() {
  FORCE_BUILD=0
  FORCE_INIT=0
  load_project_config
  session_begin
  ensure_stack
  local status=0
  exec_container ${1+"$@"} || status=$?
  session_end
  return "$status"
}
