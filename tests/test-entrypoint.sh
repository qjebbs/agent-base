#!/usr/bin/env bash
# scripts/entrypoint.sh：容器入口生命周期
#   - pi 懒启动：只保活 herdr server，不自动开 pi（pi 缺席/退出都不重开）
#   - 工具安装失败：告警并重试，容器主进程不退出
set -uo pipefail
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"

if ! command -v jq >/dev/null 2>&1; then
  start_suite "scripts/entrypoint.sh"
  skip_suite "scripts/entrypoint.sh" "未安装 jq"
fi

start_suite "scripts/entrypoint.sh：看护 herdr（pi 懒启动）"
start_tmp

# ---- 夹具：假 herdr / 假 pi / 已初始化完成的 HOME ----
cat > "$tests_tmp/herdr-stub" <<'SHIM'
#!/usr/bin/env bash
printf 'herdr %s\n' "$*" >> "${HERDR_LOG:?}"
case "$1" in
  --version) echo "herdr 0.9.5" ;;
  status) echo "status: running" ;;
  server) exec sleep 999 ;;
  agent)
    case "$2" in
      list)
        if [ -f "${HERDR_NO_AGENT:-/nonexistent}" ]; then
          echo '{"result":{"agents":[]}}'
        else
          echo '{"result":{"agents":[{"agent":"pi"}]}}'
        fi ;;
      start) echo '{"type":"agent_started"}' ;;
      *) exit 0 ;;
    esac ;;
  pane) echo '{"result":{"panes":[{"pane_id":"p1","agent":null,"focused":true}]}}' ;;
  workspace) echo '{"result":{"root_pane":{"pane_id":"p2"}}}' ;;
  *) exit 0 ;;
esac
exit 0
SHIM
chmod +x "$tests_tmp/herdr-stub"
mkdir -p "$tests_tmp/bin" "$tests_tmp/home/.local/bin"
cp "$tests_tmp/herdr-stub" "$tests_tmp/bin/herdr"
cp "$tests_tmp/herdr-stub" "$tests_tmp/home/.local/bin/herdr"
cat > "$tests_tmp/home/.local/bin/pi" <<'SHIM'
#!/usr/bin/env bash
[ "${1:-}" = "--version" ] && echo "1.12.0"
exit 0
SHIM
chmod +x "$tests_tmp/home/.local/bin/pi"

# 已初始化：pi 的 agent 目录链接 + post-create 标记
mkdir -p "$tests_tmp/home/.pi-box-data/pi-agent" "$tests_tmp/home/.pi"
ln -s "$tests_tmp/home/.pi-box-data/pi-agent" "$tests_tmp/home/.pi/agent"
touch "$tests_tmp/home/.pi-box-init-done"

proj="$tests_tmp/proj"
mkdir -p "$proj"

no_agent="$tests_tmp/no-agent"
out_file="$tests_tmp/entrypoint.log"
herdr_log="$tests_tmp/herdr.log"

start_entrypoint() { # <home> <out_file> <herdr_log>
  : > "$3"
  env HOME="$1" PI_BOX_REPO="$proj" PI_BOX_PROJECT=tproj \
    PATH="$tests_tmp/bin:$PATH" \
    HERDR_LOG="$3" HERDR_NO_AGENT="$no_agent" \
    PI_VERSION=1.12.0 HERDR_VERSION=0.9.5 PI_BOX_WATCH_INTERVAL=1 \
    bash "$repo_dir/scripts/entrypoint.sh" > "$2" 2>&1 &
  ep_pid=$!
}

wait_for() { # <文件> <needle> [最多轮数（0.5s/轮）]
  local f="$1" needle="$2" max="${3:-20}" i=0
  while [ "$i" -lt "$max" ]; do
    grep -qF -- "$needle" "$f" 2>/dev/null && return 0
    sleep 0.5
    i=$((i + 1))
  done
  return 1
}

stop_entrypoint() {
  kill "$ep_pid" 2>/dev/null || true
  wait "$ep_pid" 2>/dev/null || true
}

# ======== 1) 看护循环保活 herdr，不启 pi ========
start_entrypoint "$tests_tmp/home" "$out_file" "$herdr_log"
wait_for "$herdr_log" "herdr status"
if kill -0 "$ep_pid" 2>/dev/null; then
  pass "entrypoint 保持运行（不退出）"
else
  fail "entrypoint 保持运行（不退出）" "$(cat "$out_file" 2>/dev/null)"
fi
sleep 2
assert_not_grep "agent start" "$herdr_log" "容器启动不自动开 pi（懒启动）"
assert_not_grep "agent list" "$herdr_log" "看护循环不查 pi agent"

# 模拟「pi 不存在 / 退出」：不自动重开，容器继续跑
: > "$no_agent"
sleep 2
assert_not_grep "agent start" "$herdr_log" "pi 缺席时不自动开 pi"
if kill -0 "$ep_pid" 2>/dev/null; then
  pass "herdr 保活循环持续运行"
else
  fail "herdr 保活循环持续运行" "$(cat "$out_file" 2>/dev/null)"
fi
n1="$(count_of 'herdr status' "$herdr_log")"
sleep 2
n2="$(count_of 'herdr status' "$herdr_log")"
if [ "$n2" -gt "$n1" ]; then
  pass "看护循环按间隔轮询 herdr server"
else
  fail "看护循环按间隔轮询 herdr server" "status 调用次数未增加：$n1 → $n2"
fi
stop_entrypoint
rm -f "$no_agent"

# ======== 2) 工具装不上：告警并重试，不退出容器 ========
home2="$tests_tmp/home2"
mkdir -p "$home2" "$tests_tmp/bin2"
cat > "$tests_tmp/bin2/npm" <<'SHIM'
#!/usr/bin/env bash
echo "npm stub: 假装安装失败" >&2
exit 1
SHIM
chmod +x "$tests_tmp/bin2/npm"
out2="$tests_tmp/entrypoint2.log"
env -u PI_VERSION -u HERDR_VERSION HOME="$home2" PI_BOX_REPO="$proj" PI_BOX_PROJECT=tproj \
  PATH="$tests_tmp/bin2:$PATH" PI_BOX_WATCH_INTERVAL=1 \
  bash "$repo_dir/scripts/entrypoint.sh" > "$out2" 2>&1 &
ep2=$!
i=0
while [ "$i" -lt 20 ]; do
  grep -qF "工具安装失败" "$out2" 2>/dev/null && break
  sleep 0.5
  i=$((i + 1))
done
assert_grep "工具安装失败" "$out2" "工具安装失败时给出告警并重试"
if kill -0 "$ep2" 2>/dev/null; then
  pass "工具安装失败时容器主进程不退出"
else
  fail "工具安装失败时容器主进程不退出" "$(cat "$out2" 2>/dev/null)"
fi
kill "$ep2" 2>/dev/null || true
wait "$ep2" 2>/dev/null || true

finish
