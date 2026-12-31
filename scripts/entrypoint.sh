#!/usr/bin/env bash
# 容器入口：确保共享工具 → 拉起 herdr 常驻服务 → 等初始化完成 → 在 pane 里常驻 pi → 保活容器。
# 由 compose 的 command 调起：/opt/agent-base/scripts/entrypoint.sh（base 仓库只读挂载）。
set -euo pipefail

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="${AGENT_REPO:?AGENT_REPO 未设置（compose environment 应注入 /workspaces/<project>）}"
cd "$REPO" 2>/dev/null || true

export SHELL=/bin/zsh
export ZDOTDIR="$REPO/.vscode/shell"

# ---- 0) 共享工具卷（~/.local）里的 pi / herdr：首次启动或版本变更时安装 ----
if ! bash "$script_dir/ensure-tools.sh"; then
  echo "[entrypoint] ERROR: 工具安装失败（pi/herdr），herdr 与 pi 未启动；修复后在容器内重跑 $script_dir/ensure-tools.sh。" >&2
  exec sleep infinity
fi

herdr_running() {
  case "$(herdr status 2>/dev/null || true)" in
    *"status: running"*) return 0 ;;
    *) return 1 ;;
  esac
}

# ---- 1) herdr headless server 常驻（已在跑就跳过）----
server_pid=""
if ! herdr_running; then
  herdr server >/dev/null 2>&1 &
  server_pid=$!
fi
for _ in $(seq 1 75); do
  herdr_running && break
  sleep 0.2
done
if ! herdr_running; then
  echo "[entrypoint] ERROR: herdr server 未在 15s 内就绪；跳过 pi 启动。" >&2
  exec sleep infinity
fi

# ---- 2) 等初始化完成（post-create.sh 末尾写 $HOME/.agent-init-done）----
waited=0
until [ -f "$HOME/.agent-init-done" ] && [ -L "$HOME/.pi/agent" ]; do
  if [ "$waited" -ge 1800 ]; then
    echo "[entrypoint] ERROR: 等初始化完成超过 30 分钟（post-create.sh 未跑或失败？）；跳过 pi 启动。herdr server 仍在跑。" >&2
    exec sleep infinity
  fi
  sleep 1
  waited=$((waited + 1))
done

# ---- 3) 在 herdr pane 里常驻 pi ----
bash "$script_dir/ensure-pi.sh" \
    || echo "[entrypoint] ERROR: ensure-pi 失败（明细见上）。herdr server 仍在跑，可手动起 pi。" >&2

# ---- 4) 保活容器并看护 herdr server ----
# 不 exec sleep：留着 bash 回收子进程，server 意外退出时重启并补齐 pi。
# 本脚本若是接已运行的 server（server_pid 为空），就只保活容器。
if [ -z "$server_pid" ]; then
  exec sleep infinity
fi
while true; do
  wait "$server_pid" 2>/dev/null || true
  echo "[entrypoint] WARNING: herdr server 退出，1s 后重启并补齐 pi…" >&2
  sleep 1
  herdr server >/dev/null 2>&1 &
  server_pid=$!
  for _ in $(seq 1 75); do
    herdr_running && break
    sleep 0.2
  done
  bash "$script_dir/ensure-pi.sh" \
      || echo "[entrypoint] ERROR: ensure-pi 失败（明细见上）。" >&2
done
