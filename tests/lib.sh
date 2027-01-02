# 测试公共助手（纯 bash，macOS 自带 bash 3.2 也能跑）。
# 用法：test-*.sh 里 source 本文件 → start_suite → start_tmp → assert_* → finish
# 约定：exit 0 = 全部通过；exit 1 = 有失败；exit 77 = 缺少依赖跳过。

tests_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
repo_dir="$(cd "$tests_dir/.." && pwd)"

tests_tmp=""
_tests_ok=0
_tests_fail=0

start_suite() {
  printf '\n== %s ==\n' "$1"
}

# 建立本测试的临时沙箱目录，路径写入全局 $tests_tmp
start_tmp() {
  # macOS 的 TMPDIR 以 / 结尾，去掉末尾斜杠避免拼出 // 双斜杠路径
  local base="${TMPDIR:-/tmp}"
  tests_tmp="$(mktemp -d "${base%/}/pi-box-test.XXXXXX")"
}

cleanup_tmp() {
  if [ -n "$tests_tmp" ] && [ -d "$tests_tmp" ]; then
    rm -rf "$tests_tmp"
  fi
  tests_tmp=""
}

pass() {
  _tests_ok=$((_tests_ok + 1))
  printf '  ok   %s\n' "$1"
}

fail() {
  _tests_fail=$((_tests_fail + 1))
  printf '  FAIL %s\n' "$1"
  if [ -n "${2:-}" ]; then
    printf '       %s\n' "$2"
  fi
}

finish() {
  cleanup_tmp
  printf '  (%d ok, %d fail)\n' "$_tests_ok" "$_tests_fail"
  if [ "$_tests_fail" -eq 0 ]; then
    exit 0
  fi
  exit 1
}

skip_suite() {
  printf '\n-- %s（跳过：%s）--\n' "$1" "$2"
  cleanup_tmp
  exit 77
}

# ---- 断言 ----

assert_eq() { # <期望> <实际> <名称>
  if [ "$1" = "$2" ]; then pass "$3"; else fail "$3" "期望 [$1]，实际 [$2]"; fi
}

assert_file() { # <路径> <名称>
  if [ -f "$1" ]; then pass "$2"; else fail "$2" "缺文件：$1"; fi
}

assert_no_file() { # <路径> <名称>
  if [ ! -e "$1" ]; then pass "$2"; else fail "$2" "不该存在：$1"; fi
}

assert_dir() { # <路径> <名称>
  if [ -d "$1" ]; then pass "$2"; else fail "$2" "缺目录：$1"; fi
}

assert_exec() { # <路径> <名称>
  if [ -x "$1" ]; then pass "$2"; else fail "$2" "不可执行：$1"; fi
}

assert_ok() { # <名称> <命令...>
  local name="$1"
  shift
  if "$@" >/dev/null 2>&1; then pass "$name"; else fail "$name" "命令失败：$*"; fi
}

assert_fail() { # <名称> <命令...>
  local name="$1"
  shift
  if "$@" >/dev/null 2>&1; then fail "$name" "命令应失败却成功：$*"; else pass "$name"; fi
}

assert_grep() { # <needle> <文件> <名称>
  if grep -qF -- "$1" "$2" 2>/dev/null; then pass "$3"; else fail "$3" "$2 不含 [$1]"; fi
}

assert_not_grep() { # <needle> <文件> <名称>
  if grep -qF -- "$1" "$2" 2>/dev/null; then fail "$3" "$2 意外含 [$1]"; else pass "$3"; fi
}

# grep 计数断言：grep -cF 允许 0 退出码为 1，自己算
count_of() { # <needle> <文件>
  grep -cF -- "$1" "$2" 2>/dev/null || true
}

assert_count() { # <期望次数> <needle> <文件> <名称>
  local got
  got="$(count_of "$2" "$3")"
  assert_eq "$1" "${got:-0}" "$4"
}

# ---- 共享夹具 ----

# 造一个假的 docker（路径 $tests_tmp/bin/docker），行为由 FAKE_* 环境变量控制：
#   FAKE_DOCKER_LOG    调用日志路径（必填）
#   FAKE_RUNNING       容器是否在跑：true/false
#   FAKE_BASE_REV_LABEL base 镜像 label 值
#   FAKE_DOCKER_INFO   fail → docker info 失败
#   FAKE_TOOLS_CHECK   ensure-tools.sh --check 退出码（默认 1 → 触发安装）
#   FAKE_READY         就绪检查退出码（默认 1 → 触发 post-create）
make_fake_docker() {
  local dir="$1"
  mkdir -p "$dir"
  cat > "$dir/docker" <<'SHIM'
#!/usr/bin/env bash
log="${FAKE_DOCKER_LOG:?FAKE_DOCKER_LOG 未设置}"
printf 'docker %s\n' "$*" >> "$log"
case "$1" in
  info)
    [ "${FAKE_DOCKER_INFO:-ok}" = fail ] && exit 1
    exit 0 ;;
  compose)
    exit 0 ;;
  image)
    if [ "${2:-}" = "inspect" ] && [ "${3:-}" = "-f" ]; then
      case "${4:-}" in
        *pi-box.rev*) printf '%s\n' "${FAKE_BASE_REV_LABEL:-}"; exit 0 ;;
        *Id*) printf 'img-%s\n' "${5:-x}"; exit 0 ;;
      esac
    fi
    exit 0 ;;
  build)
    exit 0 ;;
  inspect)
    if [ "$2" = "-f" ] && [ "${3:-}" = "{{index .Config.Labels \"pi-box.compose-rev\"}}" ]; then
      printf "%s\n" "${FAKE_COMPOSE_REV_LABEL:-}"
      exit 0
    fi
    printf "%s\n" "${FAKE_RUNNING:-false}"
    exit 0 ;;
  exec)
    case "$*" in
      *"exec -it"*) [ -n "${FAKE_EXEC_SLEEP:-}" ] && sleep "$FAKE_EXEC_SLEEP" ;;
    esac
    case "$*" in
      *"herdr agent list"*)
        # herdr 里是否有在跑的 pi agent：FAKE_PI_AGENT_FILE 存在=true
        if [ -f "${FAKE_PI_AGENT_FILE:-/nonexistent}" ]; then exit 0; else exit 1; fi ;;
      *"ensure-tools.sh --check"*) exit "${FAKE_TOOLS_CHECK:-1}" ;;
      *"agent-init-done"*|*"ready.sh"*) exit "${FAKE_READY:-1}" ;;
    esac
    exit 0 ;;
esac
exit 0
SHIM
  chmod +x "$dir/docker"
}

# 造一个 git 仓库充当远端 pi-box（只需 host/pibox 存在即可被认作有效）
make_fake_remote_base() { # <目录>
  local dir="$1"
  mkdir -p "$dir/host"
  printf '#!/usr/bin/env bash\nexit 0\n' > "$dir/host/pibox"
  chmod +x "$dir/host/pibox"
  git -C "$dir" init -q
  git -C "$dir" -c user.email=t@t -c user.name=t add -A
  git -C "$dir" -c user.email=t@t -c user.name=t commit -qm init
}

# 造一个假 pi-box（只满足 pibox_ok：有 host/pibox）
make_fake_base() { # <目录>
  mkdir -p "$1/host"
  printf '#!/usr/bin/env bash\nexit 0\n' > "$1/host/pibox"
  chmod +x "$1/host/pibox"
}
