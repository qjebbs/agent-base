#!/usr/bin/env bash
# 容器入口（compose command）：确保共享工具 → 起 herdr server → 等初始化 → 看护 herdr + pi。
# 由 /opt/agent-base/scripts/entrypoint.sh 调起（base 仓库只读挂载）。
#
# 生命周期约定：
#   - 本脚本是容器主进程，**永不主动退出**（容器保持运行）；pi 是 herdr pane 里的子进程，
#     pi 退出 / herdr server 退出 都不会让容器退出。
#   - 看护循环兜底：工具没装好 → 周期重试；herdr server 不在 → 拉起来；init 完成但 pane 里没有 pi
#     （比如 pi 退出后）→ 自动重开 pi。
#   - 容器被 docker 停止/重启后，compose 的 restart: unless-stopped 会再拉起本脚本，自动回到「herdr + pi」就绪状态。
set -euo pipefail

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="${AGENT_REPO:?AGENT_REPO 未设置（compose environment 应注入 /workspaces/<project>）}"
cd "$REPO" 2>/dev/null || true

export SHELL=/bin/zsh
export ZDOTDIR="$REPO/.agent/zsh"

. "$script_dir/lib/herdr.sh"

WATCH_INTERVAL="${AGENT_WATCH_INTERVAL:-5}"   # 看护循环间隔（秒）
INIT_TIMEOUT="${AGENT_INIT_TIMEOUT:-1800}"    # 等 post-create 完成的上限（秒），超时只告警

log() { echo "[entrypoint] $*" >&2; }

init_done() {
  [ -f "$HOME/.agent-init-done" ] && [ -L "$HOME/.pi/agent" ]
}

# 0) 共享工具卷里的 pi / herdr：装不上就周期重试（不退出，方便修好后自愈）
while true; do
  bash "$script_dir/ensure-tools.sh" --check >/dev/null 2>&1 && break
  if bash "$script_dir/ensure-tools.sh"; then
    break
  fi
  log "ERROR: 工具安装失败（pi/herdr），30s 后重试；也可在容器内重跑 $script_dir/ensure-tools.sh。"
  sleep 30
done

# 1) 起 herdr server（尽早就绪，供 `agent up` 的 herdr 就绪检查与 herdr attach 用）
while ! ensure_herdr_server; do
  log "ERROR: herdr server 未在 15s 内就绪；${WATCH_INTERVAL}s 后重试。"
  sleep "$WATCH_INTERVAL"
done

# 2) 等初始化完成（post-create.sh 末尾写标记；超时只告警，循环继续等）
waited=0
until init_done; do
  if [ "$waited" -ge "$INIT_TIMEOUT" ]; then
    log "ERROR: 等初始化完成超过 ${INIT_TIMEOUT}s（post-create.sh 未跑或失败？）；暂不启动 pi，初始化完成后会自动补上。"
    break
  fi
  sleep 1
  waited=$((waited + 1))
done

# 3) 看护循环：确保 herdr server 在跑 + 补齐 pi（pi 退出后自动重开）
last_warn=""
while true; do
  if init_done; then
    if out="$(bash "$script_dir/ensure-pi.sh" 2>&1)"; then
      last_warn=""
    else
      # 只在错误内容变化时告警，避免每轮刷屏
      if [ "$out" != "$last_warn" ]; then
        log "WARNING: 补齐 herdr/pi 未成功：${out:-ensure-pi 失败}"
        last_warn="$out"
      fi
    fi
  fi
  sleep "$WATCH_INTERVAL"
done
