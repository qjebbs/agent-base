# 会话租约与自动停机（宿主侧）。
# 不变量：容器在跑 → 必有一个与之配套的 reaper（pibox __reap，每项目至多一个）；
# 所有停机判断只在 reaper 主循环里做：
#   - 有宿主会话租约（pibox zsh/pi/herdr）或 herdr 里有 pi 在跑：保持容器；
#   - 都没有：空闲达到 PI_BOX_IDLE_STOP（默认 0）后 compose stop。
# 宿主会话退出时只需删除自己的租约，不需要管“是不是最后一个”、也不用拉起 reaper。
# 前置条件：load_project_config 已执行（PROJECT 就绪）；$base_dir 已设置。
#
# 热路径（reaper 轮询）只用 bash 内建（glob/read/kill -0/SECONDS），不 fork 外部命令。

# 计算并缓存运行期路径：
#   ${PI_BOX_RUN_DIR:-${TMPDIR:-/tmp}/pi-box-run-<uid>}/<PROJECT>/{sessions,lock,reaper.pid}
session_paths() {
  SESSION_RUN_DIR="${PI_BOX_RUN_DIR:-${TMPDIR:-/tmp}/pi-box-run-$(id -u)}/$PROJECT"
  SESSION_SESSIONS_DIR="$SESSION_RUN_DIR/sessions"
  SESSION_LOCK_DIR="$SESSION_RUN_DIR/lock"
}

# 项目级互斥锁（mkdir 原子；兼容 macOS 自带 bash 3.2 且不依赖 flock）。
session_lock() {
  local i=0
  mkdir -p "$SESSION_RUN_DIR"
  while ! mkdir "$SESSION_LOCK_DIR" 2>/dev/null; do
    i=$((i + 1))
    if [ "$i" -ge 300 ]; then
      # 持锁进程异常残留：清掉重来（约 30s 后）
      rm -rf "$SESSION_LOCK_DIR" 2>/dev/null || true
      i=0
    fi
    sleep 0.1
  done
}

session_unlock() {
  rmdir "$SESSION_LOCK_DIR" 2>/dev/null || true
}

# 清理宿主进程已不存在的残留租约（kill -0 判活；租约文件内容为宿主进程 PID）。
# 只用内建：read 读 PID、kill -0 判活；租约文件由 session_begin 原子 mv 落地，不会读到半成品。
session_prune() {
  local d="${SESSION_SESSIONS_DIR:-}" f pid
  [ -n "$d" ] && [ -d "$d" ] || return 0
  for f in "$d"/*; do
    [ -f "$f" ] || continue
    pid=""
    read -r pid < "$f" 2>/dev/null || true
    case "$pid" in
      ''|*[!0-9]*) rm -f "$f" 2>/dev/null || true; continue ;;
    esac
    kill -0 "$pid" 2>/dev/null || rm -f "$f" 2>/dev/null || true
  done
}

# 当前活跃租约数，写入全局 SESSION_LIVE_COUNT（不 fork 子 shell）
session_live_count() {
  local d="${SESSION_SESSIONS_DIR:-}" f n=0
  SESSION_LIVE_COUNT=0
  [ -n "$d" ] && [ -d "$d" ] || return 0
  for f in "$d"/*; do
    [ -f "$f" ] || continue
    n=$((n + 1))
  done
  SESSION_LIVE_COUNT=$n
}

session_cleanup_lease() {
  if [ -n "${PI_BOX_SESSION_LEASE:-}" ]; then
    rm -f "$PI_BOX_SESSION_LEASE" 2>/dev/null || true
  fi
  PI_BOX_SESSION_LEASE=""
}

# 登记当前进程的会话租约；退出时由 EXIT trap 兜底清理。
# 先写临时文件再 mv 原子落地，避免 reaper 无锁扫描时读到空/半成品租约。
session_begin() {
  local tmp lease
  session_paths
  session_lock
  mkdir -p "$SESSION_SESSIONS_DIR"
  session_prune
  lease="$SESSION_SESSIONS_DIR/$$-${RANDOM:-0}"
  tmp="$SESSION_SESSIONS_DIR/.tmp-$$-${RANDOM:-0}"
  printf '%s\n' "$$" > "$tmp"
  mv "$tmp" "$lease"
  PI_BOX_SESSION_LEASE="$lease"
  session_unlock
  trap 'session_cleanup_lease' EXIT
}

# 确保持有当前项目配套的 reaper（已存活则跳过；在 session_lock 内防重复拉起）。
reaper_ensure() {
  [ "${PI_BOX_AUTO_STOP:-1}" = "0" ] && return 0
  command -v docker >/dev/null 2>&1 || return 0
  local pidfile pid
  session_paths
  session_lock
  mkdir -p "$SESSION_RUN_DIR"
  pidfile="$SESSION_RUN_DIR/reaper.pid"
  if [ -f "$pidfile" ]; then
    pid=""
    read -r pid < "$pidfile" 2>/dev/null || true
    case "$pid" in
      ''|*[!0-9]*) : ;;
      *) if kill -0 "$pid" 2>/dev/null; then session_unlock; return 0; fi ;;
    esac
  fi
  # 脱离当前终端与命令替换管道（stdout/stderr 进日志），否则会阻塞调用方收集输出。
  nohup bash "$base_dir/host/pibox" __reap >>"$SESSION_RUN_DIR/reaper.log" 2>&1 </dev/null &
  printf '%s\n' "$!" > "$pidfile"
  session_unlock
}

# reaper 退出时仅删除属于自己的 pidfile（避免误删后来者）。
reaper_cleanup_pidfile() {
  local pidfile="${PI_BOX_REAPER_PIDFILE:-}" cur=""
  [ -n "$pidfile" ] || return 0
  read -r cur < "$pidfile" 2>/dev/null || true
  [ "$cur" = "$$" ] && rm -f "$pidfile" 2>/dev/null || true
  return 0
}

# 会话结束：只移除自己的租约；停机由常驻 reaper 统一判断。
session_end() {
  session_cleanup_lease
  trap - EXIT
}
