#!/usr/bin/env bash
# 容器通用初始化：卷属主 → 共享工具 → 用户数据/共享模型配置 → Pi 插件 → 项目钩子 → 完成标记。
# 由宿主 `pibox up` / `pibox zsh` 在就绪检查失败时（或 --init）通过 docker exec 调用；entrypoint 等本脚本的完成标记。
# 项目钩子：$PI_BOX_REPO/.pi-box/docker/post-create.sh（如 uv sync / go mod download），失败则不写标记。
set -euo pipefail

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="${PI_BOX_REPO:?PI_BOX_REPO 未设置}"
cd "$REPO" 2>/dev/null || true

# ---- 1) 卷属主兜底（新卷首次挂载可能 root 所有；只在不写时 chown）----
for d in "$HOME/.pi-box-data" "$HOME/.local" "$HOME/.cache"; do
  [ -d "$d" ] || continue
  if [ ! -w "$d" ]; then
    sudo chown -R "$(id -u):$(id -g)" "$d" 2>/dev/null || {
      echo "ERROR: $d 不可写且无法 chown——检查卷挂载。" >&2
      exit 1
    }
  fi
done
# 共享配置目录是宿主 ~/.pi-box-shared 的 bind mount：容器不 chown 它，不可写时告警。
if [ -d "$HOME/.pi-box-shared" ] && [ ! -w "$HOME/.pi-box-shared" ]; then
  echo "WARNING: $HOME/.pi-box-shared 不可写（检查宿主 ~/.pi-box-shared 权限/挂载）。" >&2
fi

# ---- 2) 共享工具（pi / herdr）：入口/up 通常会先跑，这里兜底 ----
bash "$script_dir/ensure-tools.sh"

# ---- 3) 用户数据 + 共享模型配置（告警不拦截初始化）----
bash "$script_dir/init-user-data.sh" \
    || echo "WARNING: 用户数据初始化未全部成功（明细见上）。" >&2

# ---- 4) Pi 插件同步（告警不拦截初始化）----
bash "$script_dir/sync-pi-plugins.sh" \
    || echo "WARNING: Pi 插件同步未全部成功（明细见上）。" >&2

# ---- 5) 项目钩子（语言依赖同步；失败必须中止，不写完成标记）----
hook="$REPO/.pi-box/docker/post-create.sh"
if [ -f "$hook" ]; then
  ( cd "$REPO" && bash "$hook" ) || {
    echo "ERROR: 项目 post-create 钩子失败：$hook" >&2
    exit 1
  }
fi

# ---- 6) 完成标记：entrypoint 据此启动 pi；up 据此判断初始化齐全 ----
touch "$HOME/.pi-box-init-done"
