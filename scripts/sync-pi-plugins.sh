#!/usr/bin/env bash
# 按清单同步 Pi 插件：装「清单里有、当前没装」的，删「当前装了、清单没有」的。
#
# 清单 = 基础清单（/opt/pi-box/scripts/pi-plugins.conf）+ 项目可选清单
# （$PI_BOX_REPO/.pi-box/docker/pi-plugins.conf），取并集、保序去重。
# 当前已装状态：~/.pi/agent/settings.json 的 packages 字段（缺失/解析失败按空处理并告警）。
# 由通用 post-create.sh 调用（失败只告警，不拦截容器创建）。
# 退出码：0 = 全部成功（含无事可做）；1 = 有安装/移除失败。
set -euo pipefail

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
base_list="$script_dir/pi-plugins.conf"
agent_dir="${PI_CODING_AGENT_DIR:-$HOME/.pi/agent}"
settings_file="$agent_dir/settings.json"

if [[ ! -f "$base_list" ]]; then
    echo "ERROR: 未找到基础插件清单: $base_list" >&2
    exit 1
fi
if ! command -v pi >/dev/null 2>&1; then
    echo "ERROR: PATH 里没有 pi，无法同步插件" >&2
    exit 1
fi
if ! command -v jq >/dev/null 2>&1; then
    echo "ERROR: PATH 里没有 jq，无法解析 settings.json" >&2
    exit 1
fi

lists=("$base_list")
project_list="${PI_BOX_REPO:+$PI_BOX_REPO/.pi-box/docker/pi-plugins.conf}"
if [[ -n "${project_list:-}" && -f "$project_list" ]]; then
    lists+=("$project_list")
fi

desired=()
while IFS= read -r plugin; do
    desired+=("$plugin")
done < <(
    for lf in "${lists[@]}"; do
        while IFS=$' \t' read -r plugin _ || [[ -n "$plugin" ]]; do
            [[ -z "$plugin" || "$plugin" == \#* ]] && continue
            printf '%s\n' "$plugin"
        done < "$lf"
    done | awk '!seen[$0]++'
)

installed=()
if [[ -f "$settings_file" ]]; then
    if jq -e . "$settings_file" >/dev/null 2>&1; then
        while IFS= read -r pkg; do
            [[ -n "$pkg" ]] && installed+=("$pkg")
        done < <(jq -r '.packages? // [] | .[] | select(type == "string")' "$settings_file")
    else
        echo "WARNING: 无法解析 ${settings_file}；按未装任何插件处理" >&2
    fi
fi

in_list() {
    local d
    for d in ${desired[@]+"${desired[@]}"}; do
        [[ "$d" == "$1" ]] && return 0
    done
    return 1
}
in_installed() {
    local i
    for i in ${installed[@]+"${installed[@]}"}; do
        [[ "$i" == "$1" ]] && return 0
    done
    return 1
}

to_install=()
to_remove=()
for d in ${desired[@]+"${desired[@]}"}; do
    in_installed "$d" || to_install+=("$d")
done
for i in ${installed[@]+"${installed[@]}"}; do
    in_list "$i" || to_remove+=("$i")
done

if (( ${#to_install[@]} == 0 && ${#to_remove[@]} == 0 )); then
    exit 0
fi

failed=0
for src in ${to_install[@]+"${to_install[@]}"}; do
    if pi install "$src" >/dev/null 2>&1; then
        :
    else
        echo "WARNING: 安装失败: ${src}（可手动重跑: pi install ${src}）" >&2
        failed=1
    fi
done
for src in ${to_remove[@]+"${to_remove[@]}"}; do
    if pi remove "$src" >/dev/null 2>&1; then
        :
    else
        echo "WARNING: 移除失败: ${src}（可手动重跑: pi remove ${src}）" >&2
        failed=1
    fi
done

if (( failed )); then
    echo "WARNING: 有插件操作失败（明细见上），可重跑本脚本。" >&2
    exit 1
fi
