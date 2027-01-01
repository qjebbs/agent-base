#!/usr/bin/env bash
# scripts/entrypoint.sh：容器入口生命周期（看护 herdr/pi、pi 退出后自动重开、工具失败重试不退出）
set -uo pipefail
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"

if ! command -v jq >/dev/null 2>&1; then
  start_suite "scripts/entrypoint.sh"
  skip_suite "scripts/entrypoint.sh" "未安装 jq"
fi

start_suite "scripts/entrypoint.sh：看护 herdr/pi 生命周期"
start_tmp

# 假 herdr：status 报 running；agent list 由 HERDR_NO_AGENT 标志文件控制（模拟 pi 退出）；
# agent start 成功并记日志；其余给最小合法 JSON。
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

# 初始化完成标记（pi 的 agent 目录链接 + post-create 标记）
mkdir -p "$tests_tmp/home/.agent-data/pi-agent"
mkdir -p "$tests_tmp/home/.pi"
ln -s "$tests_tmp/home/.agent-data/pi-agent" "$tests_tmp/home/.pi/agent"
touch "$tests_tmp/home/.agent-init-done"

proj="$tests_tmp/proj"
mkdir -p "$proj"
herdr_log="$tests_tmp/herdr.log"
: > "$herdr_log"
no_agent="$tests_tmp/no-agent"
out_file="$tests_tmp/entrypoint.log"

env HOME="$tests_tmp/home" AGENT_REPO="$proj" AGENT_PROJECT=tproj \
  PATH="$tests_tmp/bin:$PATH" \
  HERDR_LOG="$herdr_log" HERDR_NO_AGENT="$no_agent" \
  PI_VERSION=1.12.0 HERDR_VERSION=0.9.5 AGENT_WATCH_INTERVAL=1 \
  bash "$repo_dir/scripts/entrypoint.sh" > "$out_file" 2>&1 &
ep_pid=$!

# 等它跑起来（最多 10s）
i=0
while [ "$i" -lt 20 ]; do
  grep -q "agent list" "$herdr_log" 2>/dev/null && break
  sleep 0.5
  i=$((i + 1))
done

# ---- 1) 看护循环在跑且容器主进程不退出 ----
if kill -0 "$ep_pid" 2>/dev/null; then
  pass "entrypoint 保持运行（不退出）"
else
  fail "entrypoint 保持运行（不退出）" "$(cat "$out_file" 2>/dev/null)"
fi
assert_grep "herdr status" "$herdr_log" "启动后查询 herdr server 状态"

# ---- 2) 已有 pi → 不重复起 agent ----
assert_not_grep "agent start" "$herdr_log" "已有 pi agent 时不重复启动"

# ---- 3) 模拟 pi 退出（agent list 变空）→ 自动重开 pi ----
: > "$no_agent"
i=0
while [ "$i" -lt 20 ]; do
  grep -q "agent start" "$herdr_log" 2>/dev/null && break
  sleep 0.5
  i=$((i + 1))
done
assert_grep "agent start pi" "$herdr_log" "pi 退出后自动重新启动"
if kill -0 "$ep_pid" 2>/dev/null; then
  pass "pi 退出后容器主进程仍在运行"
else
  fail "pi 退出后容器主进程仍在运行" "$(cat "$out_file" 2>/dev/null)"
fi

kill "$ep_pid" 2>/dev/null || true
wait "$ep_pid" 2>/dev/null || true

# ---- 4) 工具装不上：入口告警并重试，不退出容器 ----
home2="$tests_tmp/home2"
mkdir -p "$home2" "$tests_tmp/bin2"
cat > "$tests_tmp/bin2/npm" <<'SHIM'
#!/usr/bin/env bash
echo "npm stub: 假装安装失败" >&2
exit 1
SHIM
chmod +x "$tests_tmp/bin2/npm"
out2="$tests_tmp/entrypoint2.log"
env -u PI_VERSION -u HERDR_VERSION HOME="$home2" AGENT_REPO="$proj" AGENT_PROJECT=tproj \
  PATH="$tests_tmp/bin2:$PATH" AGENT_WATCH_INTERVAL=1 \
  bash "$repo_dir/scripts/entrypoint.sh" > "$out2" 2>&1 &
ep2=$!
i=0
while [ "$i" -lt 20 ]; do
  grep -q "工具安装失败" "$out2" 2>/dev/null && break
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
