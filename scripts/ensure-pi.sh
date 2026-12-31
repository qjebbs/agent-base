#!/usr/bin/env bash
# 确保 herdr 会话里有一个 pi agent（没有就在 pane 里起一个）。幂等，可在容器内随时跑。
# 供两处调用：容器入口 entrypoint.sh；宿主 herdr 命令（经 agent up 在容器内执行）。
set -euo pipefail

REPO="${AGENT_REPO:?AGENT_REPO 未设置}"
PROJECT="${AGENT_PROJECT:-$(basename "$REPO")}"

herdr_running() {
  case "$(herdr status 2>/dev/null || true)" in
    *"status: running"*) return 0 ;;
    *) return 1 ;;
  esac
}

# herdr server 不在就起一个（正常由容器入口起；这是 server 意外退出等情况的兜底）
if ! herdr_running; then
  if command -v setsid >/dev/null 2>&1; then
    setsid herdr server >/dev/null 2>&1 < /dev/null &
  else
    herdr server >/dev/null 2>&1 &
  fi
  for _ in $(seq 1 75); do
    herdr_running && break
    sleep 0.2
  done
  if ! herdr_running; then
    echo "ensure-pi: ERROR herdr server 未能在 15s 内启动。" >&2
    exit 1
  fi
fi

# 已有 pi agent？直接返回（退出后 herdr 会清掉 agent 记录，这里就是「有没有」的事实来源）
if herdr agent list 2>/dev/null | jq -e '.result.agents | any(.agent == "pi")' >/dev/null 2>&1; then
  exit 0
fi

# 找一个当前没有 agent 的 pane（优先 focused）；没有就新建一个 workspace
find_free_pane() {
  herdr pane list 2>/dev/null | jq -r '
    (.result.panes | map(select(.agent == null)) | (map(select(.focused)) + .)[0].pane_id) // empty
  ' 2>/dev/null || true
}

pane="$(find_free_pane)"
if [ -z "$pane" ]; then
  pane="$(herdr workspace create --cwd "$REPO" --label "$PROJECT" --no-focus 2>/dev/null \
          | jq -r '.result.root_pane.pane_id // empty' 2>/dev/null || true)"
fi
if [ -z "$pane" ]; then
  echo "ensure-pi: ERROR 取不到可用的 herdr pane（pane list 与 workspace create 都没给）。" >&2
  exit 1
fi

# pane 的 shell 刚起/刚退出 pi 时可能还没回到提示符；agent start 要求 pane 在交互提示符上，重试几次。
for attempt in 1 2 3; do
  out="$(herdr agent start pi --kind pi --pane "$pane" --timeout 45000 2>&1 || true)"
  case "$out" in
    *'"type":"agent_started"'*)
      exit 0
      ;;
  esac
  echo "ensure-pi: agent start 第 ${attempt} 次未成功：$(printf '%s' "$out" | head -c 300)" >&2
  sleep 1
done

echo "ensure-pi: ERROR 3 次尝试后仍未能在 $pane 启动 pi。" >&2
exit 1
