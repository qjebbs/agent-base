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
  session_arm_reaper grace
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
}

# up [--build|--rebuild] [--init]：只确保容器就绪（镜像/容器/初始化/工具），不进入容器；给脚本/CI 用。
# 不登记会话租约；之后没有会话也没有 pi 时立即自动停容器（也可用 PI_BOX_IDLE_STOP 加空闲宽限）。
# 环境变量：PI_BOX_IDLE_STOP（默认 0 秒 = 立即停；>0 则无人使用/后台 pi 退出后等这么久）、
#           PI_BOX_REAP_INTERVAL（默认 10 秒）、PI_BOX_AUTO_STOP=0 关闭自动停机。
cmd_up() {
  parse_stack_flags ${1+"$@"}
  ensure_stack
  session_arm_reaper grace
}

# __reap [grace]：后台停机看护（由会话退出 / pibox up 用 nohup 拉起）。
# 规则：
#   - 有新会话租约（live > 0）：保持容器，空闲计时清零；
#   - herdr 里还有 pi agent 在跑：保持容器（后台 pi 继续干活），空闲计时清零；
#   - 无会话、无 pi → 停容器（默认立即；设了 PI_BOX_IDLE_STOP>0 时，最后活动是
#     pibox up / 后台 pi 退出则等空闲秒数，宿主会话退出仍立即）。
# 环境变量：PI_BOX_IDLE_STOP（默认 0 秒）、PI_BOX_REAP_INTERVAL（默认 10 秒）。
cmd_reap() {
  local grace=0
  [ "${1:-}" = "grace" ] && grace=1
  load_project_config
  require_docker
  resolve_compose
  init_docker_exec
  local interval="${PI_BOX_REAP_INTERVAL:-10}"
  local idle="${PI_BOX_IDLE_STOP:-0}"
  local seen_pi=0 prev_session=0 idle_since="" live now elapsed

  container_has_pi_agent && seen_pi=1
  while true; do
    container_running || return 0
    session_lock
    session_prune
    live="$(session_live_count)"
    session_unlock
    if [ "$live" -gt 0 ]; then
      prev_session=1
      idle_since=""
      sleep "$interval"
      continue
    fi
    if container_has_pi_agent; then
      seen_pi=1
      prev_session=0
      idle_since=""
      sleep "$interval"
      continue
    fi
    if [ "$prev_session" -eq 1 ] || { [ "$seen_pi" -eq 0 ] && [ "$grace" -eq 0 ]; }; then
      break
    fi
    now="$(date +%s)"
    [ -n "$idle_since" ] || idle_since="$now"
    elapsed=$((now - idle_since))
    [ "$elapsed" -ge "$idle" ] && break
    sleep "$interval"
  done

  # 停容器前在锁里再确认（防新会话刚登记就被停）
  session_lock
  session_prune
  live="$(session_live_count)"
  if [ "$live" -eq 0 ] && container_running && ! container_has_pi_agent; then
    "${COMPOSE[@]}" stop || true
  fi
  session_unlock
  rm -f "$(session_run_dir)/reaper.pid" 2>/dev/null || true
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
