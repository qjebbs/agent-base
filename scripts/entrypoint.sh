#!/usr/bin/env bash
# 容器入口（compose command）：确保共享工具 → 起 herdr server → 看护 herdr（保活容器）。
# 由 /opt/pi-box/scripts/entrypoint.sh 调起（base 仓库只读挂载）。
#
# 生命周期约定：
#   - 本脚本是容器主进程，看护循环常驻（pi 退出不会让容器退出）；只在收到
#     SIGTERM（宿主自动停机 / docker stop）或 SIGINT 时退出。
#   - pi **懒启动**：容器启动不自动开 pi，需要时才起——
#       * 宿主 `herdr` 命令：attach 前先 ensure-pi，保证 pane 里有 pi；
#       * 宿主 `pi` 命令：直接在容器里开 pi。
#   - 看护循环：herdr server 挂了会被重新拉起；共享工具装不上会周期重试。
#   - 宿主自动停机（docker compose stop）发 SIGTERM 时尽快退出，不等看护循环的 sleep 跑完。
set -euo pipefail

trap 'exit 0' TERM INT

# 可被 SIGTERM 立即打断的等待（直接 sleep 会让 shutdown 等到 sleep 结束）
wait_interval() {
  sleep "${1:-1}" &
  wait $! || true
}

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="${PI_BOX_REPO:?PI_BOX_REPO 未设置（compose environment 应注入 /workspaces/<project>）}"
cd "$REPO" 2>/dev/null || true

export SHELL=/bin/zsh

. "$script_dir/lib/herdr.sh"

WATCH_INTERVAL="${PI_BOX_WATCH_INTERVAL:-5}"   # 看护循环间隔（秒）

log() { echo "[entrypoint] $*" >&2; }

# 0) 共享工具卷里的 pi / herdr：装不上就周期重试（不退出，方便修好后自愈）
while true; do
  bash "$script_dir/ensure-tools.sh" --check >/dev/null 2>&1 && break
  if bash "$script_dir/ensure-tools.sh"; then
    break
  fi
  log "ERROR: 工具安装失败（pi/herdr），30s 后重试；也可在容器内重跑 $script_dir/ensure-tools.sh。"
  wait_interval 30
done

# 1) 起 herdr server（尽早就绪，供 `pibox up`/`pibox zsh` 的 herdr 就绪检查与 herdr attach 用）
while ! ensure_herdr_server; do
  log "ERROR: herdr server 未在 15s 内就绪；${WATCH_INTERVAL}s 后重试。"
  wait_interval "$WATCH_INTERVAL"
done

# 2) 看护循环：只保活 herdr server（pi 不常驻，按需由 `herdr` / `pi` 命令启动）
last_warn=""
while true; do
  if ! ensure_herdr_server; then
    if [ "herdr down" != "$last_warn" ]; then
      log "WARNING: herdr server 未就绪，${WATCH_INTERVAL}s 后重试。"
      last_warn="herdr down"
    fi
  else
    last_warn=""
  fi
  wait_interval "$WATCH_INTERVAL"
done
