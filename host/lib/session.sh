# 会话租约与自动停机（宿主侧）。
# pibox zsh / pi / herdr 进入容器期间登记一个租约文件；最后一个会话退出后，
# 由后台 reaper（pibox __reap）决定停容器：
#   - 没有请求/后台 pi：立即 compose stop（最后一个会话退出即停，默认空闲 0 秒）；
#   - herdr 里还有 pi 在跑：保持容器运行，等 pi 全部退出后（按 PI_BOX_IDLE_STOP，默认 0）停。
# 前置条件：load_project_config 已执行（PROJECT 就绪）；$base_dir 已设置。

# 运行期状态目录：${PI_BOX_RUN_DIR:-${TMPDIR:-/tmp}/pi-box-run-<uid>}/<PROJECT>/
session_run_dir() {
  printf '%s/%s\n' "${PI_BOX_RUN_DIR:-${TMPDIR:-/tmp}/pi-box-run-$(id -u)}" "$PROJECT"
}

session_sessions_dir() {
  printf '%s/sessions\n' "$(session_run_dir)"
}

# 项目级互斥锁（mkdir 原子；兼容 macOS 自带 bash 3.2 且不依赖 flock）。
session_lock() {
  local lock i=0
  lock="$(session_run_dir)/lock"
  mkdir -p "$(session_run_dir)"
  while ! mkdir "$lock" 2>/dev/null; do
    i=$((i + 1))
    if [ "$i" -ge 300 ]; then
      # 持锁进程异常残留：清掉重来（约 30s 后）
      rm -rf "$lock" 2>/dev/null || true
      i=0
    fi
    sleep 0.1
  done
}

session_unlock() {
  rmdir "$(session_run_dir)/lock" 2>/dev/null || true
}

# 清理宿主进程已不存在的残留租约（kill -0 判活；租约文件内容为宿主进程 PID）。
session_prune() {
  local d f pid
  d="$(session_sessions_dir)"
  [ -d "$d" ] || return 0
  for f in "$d"/*; do
    [ -f "$f" ] || continue
    pid="$(head -n 1 "$f" 2>/dev/null | tr -d '[:space:]' || true)"
    case "$pid" in
      ''|*[!0-9]*) rm -f "$f" 2>/dev/null || true; continue ;;
    esac
    kill -0 "$pid" 2>/dev/null || rm -f "$f" 2>/dev/null || true
  done
}

# 当前活跃租约数（先清理残留）
session_live_count() {
  local d f n=0
  d="$(session_sessions_dir)"
  [ -d "$d" ] || { printf '0\n'; return 0; }
  for f in "$d"/*; do
    [ -f "$f" ] || continue
    n=$((n + 1))
  done
  printf '%s\n' "$n"
}

session_cleanup_lease() {
  if [ -n "${PI_BOX_SESSION_LEASE:-}" ]; then
    rm -f "$PI_BOX_SESSION_LEASE" 2>/dev/null || true
  fi
  PI_BOX_SESSION_LEASE=""
}

# 登记当前进程的会话租约；退出时由 EXIT trap 兜底清理。
session_begin() {
  local d
  session_lock
  d="$(session_sessions_dir)"
  mkdir -p "$d"
  session_prune
  PI_BOX_SESSION_LEASE="$d/$$-${RANDOM:-0}"
  printf '%s\n' "$$" > "$PI_BOX_SESSION_LEASE"
  session_unlock
  trap 'session_cleanup_lease' EXIT
}

# 无活跃租约时拉起后台 reaper。
#   session_arm_reaper       普通模式：无 pi 时立即停（最后一个会话退出即停）
#   session_arm_reaper grace 宽限模式：无 pi 时也先等 PI_BOX_IDLE_STOP 空闲（供 pibox up 用）
session_arm_reaper() {
  local grace="${1:-0}" n run pidfile pid extra
  [ "${PI_BOX_AUTO_STOP:-1}" = "0" ] && return 0
  command -v docker >/dev/null 2>&1 || return 0
  session_lock
  session_prune
  n="$(session_live_count)"
  session_unlock
  [ "$n" -eq 0 ] || return 0

  run="$(session_run_dir)"
  mkdir -p "$run"
  pidfile="$run/reaper.pid"
  if [ -f "$pidfile" ]; then
    pid="$(head -n 1 "$pidfile" 2>/dev/null | tr -d '[:space:]' || true)"
    case "$pid" in
      ''|*[!0-9]*) : ;;
      *) kill -0 "$pid" 2>/dev/null && return 0 ;;
    esac
  fi
  extra=""
  case "$grace" in 1|grace) extra="grace" ;; esac
  # 脱离当前终端与命令替换管道（stdout/stderr 进日志），否则会阻塞调用方收集输出。
  nohup bash "$base_dir/host/pibox" __reap $extra >>"$run/reaper.log" 2>&1 </dev/null &
  printf '%s\n' "$!" > "$pidfile"
}

# 会话结束：移除租约；若是最后一个会话则拉起后台 reaper。
session_end() {
  session_cleanup_lease
  trap - EXIT
  session_arm_reaper
}
