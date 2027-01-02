#!/usr/bin/env bash
# 初始化用户数据（开发容器）：把容器里的用户数据与模型配置接到卷上。
#
#   1) 项目卷 ~/.pi-box-data/{pi-agent,zsh-history,ssh}：符号链接 ~/.pi/agent、~/.ssh、
#      ~/.zsh_history。非空真实目录拒绝覆盖（--force 仅限卷侧对应目录为空时移入）；
#      ~/.ssh 卷侧目录收紧 700（ssh 对权限敏感）。
#   2) 共享配置目录 ~/.pi-box-shared（宿主 ~/.pi-box-shared 挂入）：auth.json / models.json
#      软链进 ~/.pi/agent（模型配置所有项目共用一份）；env 为跨项目全局环境变量
#      （容器 ~/.zshrc 会 source）；models-store.json 是 pi
#      运行时缓存，留在各项目卷本地（不共享，避免宿主 bind 写入/锁问题）。
#      settings.shared.json 里的模型键合并进项目 settings.json（共享键覆盖同名键，packages
#      等仍项目独立）；首次共享没有该文件时从项目 settings.json 提取模型键建它。
#   3) ~/.zshrc：生成/刷新（托管标记），source 同目录 zsh-history.zsh 与 zsh-interactive.zsh。
#   4) $PI_BOX_REPO 写入 ~/.pi/agent/trust.json（容器内工作区默认受信任，项目级 .pi/settings.json 生效）。
#
# 用法：bash init-user-data.sh [--force]
# 退出码：0 成功；1 有失败/告警（卷未挂载、拒绝覆盖、目标不可写等）。
set -euo pipefail

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
history_config="$script_dir/zsh-history.zsh"
interactive_config="$script_dir/zsh-interactive.zsh"
user_data_dir="${PI_BOX_USER_DATA_DIR:-$HOME/.pi-box-data}"
shared_dir="${PI_BOX_SHARED_DIR:-$HOME/.pi-box-shared}"
pi_agent_dir="${PI_CODING_AGENT_DIR:-$HOME/.pi/agent}"
ssh_dir="$HOME/.ssh"
zsh_history_file="$HOME/.zsh_history"
zsh_history_target="$user_data_dir/zsh-history/zsh_history"
zshrc_file="$HOME/.zshrc"
marker="pi-box:init-user-data"
legacy_marker="agent:init-user-data"  # 兼容旧容器里已生成的 ~/.zshrc
force=0
if [[ "${1:-}" == "--force" ]]; then force=1; fi
failed=0

# apply_mode <path> <mode>：mode 非空时收紧权限，失败仅告警
apply_mode() {
  local path="$1" mode="$2"
  [ -n "$mode" ] || return 0
  chmod "$mode" "$path" 2>/dev/null || echo "WARNING: 无法收紧 $path 为 ${mode}。" >&2
  return 0
}

# ensure_symlink <link> <target> <label> <dir|file> [chmod]
# 确保 <link> 是指向 <target> 的符号链接（容器内用户数据接到项目卷的统一逻辑）：
#   - 已是正确链接：校验目标可写（file 类型目标不存在时先 touch）；可选 chmod
#   - 空真实目录：改成链接
#   - 非空真实目录 + --force 且卷侧为空：内容迁入卷后改成链接
#   - 其余情况：不覆盖，打印修复提示，返回 1（调用方计入 failed）
ensure_symlink() {
  local link="$1" target="$2" label="$3" kind="$4" mode="${5:-}"
  local cur
  if [[ -L "$link" ]]; then
    cur="$(readlink "$link")"
    if [[ "$cur" != "$target" ]]; then
      echo "WARNING: $link 指向 ${cur}（非 ${target}），保持不动。" >&2
      return 1
    fi
    if [[ "$kind" == "file" && ! -e "$target" ]]; then
      touch "$target" 2>/dev/null || {
        echo "WARNING: $link -> $target 但目标不存在且无法创建。" >&2
        return 1
      }
    fi
    if [[ ! -w "$target" ]]; then
      echo "WARNING: $link -> $target 但目标不可写（查卷属主/chown）。" >&2
      return 1
    fi
    apply_mode "$target" "$mode"
    return 0
  fi
  if [[ -e "$link" ]]; then
    if [[ "$kind" == "dir" && -d "$link" && -z "$(ls -A "$link")" ]]; then
      { rmdir "$link" && ln -s "$target" "$link"; } || return 1
      apply_mode "$target" "$mode"
      return 0
    fi
    if [[ "$kind" == "dir" && $force -eq 1 && -d "$link" && -z "$(ls -A "$target")" ]]; then
      { cp -a "$link/." "$target/" && rm -rf "$link" && ln -s "$target" "$link"; } || return 1
      apply_mode "$target" "$mode"
      return 0
    fi
    if [[ "$kind" == "file" ]]; then
      echo "WARNING: $link 是普通文件——历史在容器 overlay 层，重建会丢。" >&2
      echo "         如历史内容不重要：rm $link 后重跑本脚本切换到卷持久化。" >&2
    else
      echo "WARNING: $link 是非符号链接的非空真实存在——不覆盖。" >&2
      echo "         确认内容可弃后 rm -rf $link 再重跑，或 --force（卷侧 $label 为空时移入卷）。" >&2
      if [[ $force -eq 1 ]]; then
        echo "         （--force 被忽略：卷侧 $label 非空，不允许移动。）" >&2
      fi
    fi
    return 1
  fi
  if [[ "$kind" == "file" ]]; then
    touch "$target" 2>/dev/null || {
      echo "WARNING: 无法创建 ${target}（目录不可写？）；跳过链接。" >&2
      return 1
    }
  fi
  ln -s "$target" "$link" || return 1
  apply_mode "$target" "$mode"
  return 0
}

# ---- 0) history 配置必须在 ----
if [[ ! -f "$history_config" ]]; then
  echo "ERROR: 未找到 history 配置: $history_config" >&2
  exit 1
fi

# ---- 1) 卷挂载点与子目录 ----
if [[ ! -d "$user_data_dir" ]]; then
  echo "ERROR: 用户数据挂载点 $user_data_dir 不存在——卷 ${PROJECT:-?}-user-data 未挂载（容器未重建，或 compose 挂载缺失）。" >&2
  exit 1
fi
if ! mkdir -p "$user_data_dir/pi-agent" "$user_data_dir/zsh-history" "$user_data_dir/ssh" 2>/dev/null; then
  echo "ERROR: 无法在 $user_data_dir 下创建子目录（卷不可写？post-create 应先 chown）。" >&2
  exit 1
fi

# ---- 2) 空目录检查 ----
if [[ -z "$(ls -A "$user_data_dir/pi-agent" 2>/dev/null)" ]]; then
  echo "WARNING: $user_data_dir/pi-agent 为空——没有 pi 数据，pi 将全新开始。" >&2
  echo "         全新环境属正常；若本应有数据（如换了机器/重建了卷），检查卷挂载与来源。" >&2
fi

# ---- 3) ~/.pi/agent 符号链接 ----
pi_expected="$user_data_dir/pi-agent"
mkdir -p "$(dirname "$pi_agent_dir")"
ensure_symlink "$pi_agent_dir" "$pi_expected" pi-agent dir || failed=1

# ---- 4) ~/.zsh_history 符号链接 ----
ensure_symlink "$zsh_history_file" "$zsh_history_target" zsh-history file || failed=1

# ---- 5) ~/.ssh 符号链接（卷侧目录收紧 700）----
ssh_expected="$user_data_dir/ssh"
mkdir -p "$(dirname "$ssh_dir")"
ensure_symlink "$ssh_dir" "$ssh_expected" ssh dir 700 || failed=1

# ---- 6) 共享模型配置（~/.pi-box-shared，宿主 ~/.pi-box-shared 挂入）----
if [[ ! -d "$shared_dir" ]]; then
  echo "WARNING: 共享配置目录 $shared_dir 不存在——模型配置不共享（compose 应挂载宿主 ~/.pi-box-shared）。" >&2
  failed=1
else
  for f in auth.json models.json; do
    local_f="$pi_expected/$f"
    shared_f="$shared_dir/$f"
    # 首次：项目卷里的真实文件迁入共享
    if [[ -f "$local_f" && ! -L "$local_f" && ! -s "$shared_f" ]]; then
      if ! mv "$local_f" "$shared_f" 2>/dev/null; then
        echo "WARNING: 无法把 $local_f 迁入共享目录 ${shared_f}。" >&2
        failed=1
        continue
      fi
    fi
    # 共享缺文件时给安全空模板
    if [[ ! -e "$shared_f" ]]; then
      case "$f" in
        auth.json) printf '{}\n' > "$shared_f" 2>/dev/null || { echo "WARNING: 无法创建 ${shared_f}。" >&2; failed=1; } ;;
        models.json) printf '{"providers":{}}\n' > "$shared_f" 2>/dev/null || { echo "WARNING: 无法创建 ${shared_f}。" >&2; failed=1; } ;;
      esac
    fi
    # 共享已有内容而本地还有真实文件：共享为准，本地相同删掉，不同留备份
    if [[ -e "$local_f" && ! -L "$local_f" ]]; then
      if [[ -f "$shared_f" && -f "$local_f" ]] && cmp -s "$local_f" "$shared_f"; then
        rm -f "$local_f"
      else
        backup="$local_f.local-$(date +%Y%m%dT%H%M%S)"
        mv "$local_f" "$backup"
        echo "WARNING: $f 以共享目录为准；项目卷旧文件移存为 $backup" >&2
      fi
    fi
    # 建立/校验软链（目标不存在也允许：pi 写入会创建共享文件）
    if [[ -L "$local_f" ]]; then
      link="$(readlink "$local_f")"
      if [[ "$link" != "$shared_f" ]]; then
        echo "WARNING: $local_f 指向 ${link}（非 ${shared_f}），保持不动。" >&2
        failed=1
      fi
    elif [[ ! -e "$local_f" ]]; then
      ln -s "$shared_f" "$local_f"
    fi
  done
  chmod u+rwx "$shared_dir" 2>/dev/null || true
  for f in auth.json models.json; do
    shared_f="$shared_dir/$f"
    [[ -f "$shared_f" ]] || continue
    [[ -w "$shared_f" ]] || chmod u+rw "$shared_f" 2>/dev/null || true
    if [[ ! -r "$shared_f" ]]; then
      echo "WARNING: $shared_f 在容器内不可读（宿主文件属主/权限？）——相关配置不会被 pi 读取。" >&2
      failed=1
    elif [[ ! -w "$shared_f" ]]; then
      echo "WARNING: $shared_f 在容器内不可写（宿主文件属主/权限？）——pi 无法更新它。" >&2
      failed=1
    fi
  done

  # 旧版曾把第三方视觉插件的 vision.json 软链进共享目录；已不再管理，清理遗留软链
  legacy_vision="$pi_expected/vision.json"
  if [[ -L "$legacy_vision" ]]; then
    case "$(readlink "$legacy_vision")" in
      "$shared_dir"/vision.json) rm -f "$legacy_vision" ;;
    esac
  fi

  # models-store.json 是运行时缓存：旧版共享软链回退成项目卷本地真实文件
  local_ms="$pi_expected/models-store.json"
  if [[ -L "$local_ms" ]]; then
    ms_link="$(readlink "$local_ms")"
    if [[ "$ms_link" == "$shared_dir"/* ]]; then
      ms_tmp="$pi_expected/.models-store.$$"
      if [[ -f "$ms_link" ]] && cp "$ms_link" "$ms_tmp" 2>/dev/null && mv "$ms_tmp" "$local_ms" 2>/dev/null; then
        :
      else
        rm -f "$ms_tmp" "$local_ms"
        printf '{}\n' > "$local_ms" 2>/dev/null || true
      fi
    fi
  elif [[ ! -e "$local_ms" ]]; then
    printf '{}\n' > "$local_ms" 2>/dev/null || true
    [[ -w "$local_ms" ]] || echo "WARNING: $local_ms 不可写——pi 无法缓存 omlx 模型列表。" >&2
  fi
  if [[ -f "$local_ms" && ! -L "$local_ms" && ! -w "$local_ms" ]]; then
    echo "WARNING: $local_ms 不可写——pi 无法缓存 omlx 模型列表。" >&2
    failed=1
  fi

  # 共享模型/偏好设置：settings.shared.json 合并进项目 settings.json（共享键覆盖同名键）
  shared_settings="$shared_dir/settings.shared.json"
  settings_file="$pi_expected/settings.json"
  model_keys='["defaultProvider","defaultModel","defaultThinkingLevel","modelThinkingLevels","thinkingBudgets","enabledModels","hideThinkingBlock"]'

  if command -v jq >/dev/null 2>&1; then
    # 首次：共享没有 settings.shared.json，而项目 settings.json 有模型键 → 提取到共享
    if [[ ! -s "$shared_settings" ]] && [[ -f "$settings_file" ]]; then
      if jq -e . "$settings_file" >/dev/null 2>&1; then
        extracted="$(jq --argjson keys "$model_keys" \
          '. as $src | reduce $keys[] as $k ({}; if ($src | has($k)) then . + {($k): $src[$k]} else . end)' \
          "$settings_file" 2>/dev/null || true)"
        if [[ -n "$extracted" && "$extracted" != "{}" ]]; then
          if printf '%s\n' "$extracted" > "$shared_settings" 2>/dev/null; then
            :
          else
            echo "WARNING: 无法写入 ${shared_settings}。" >&2
            failed=1
          fi
        fi
      else
        echo "WARNING: $settings_file 无法解析，跳过模型偏好提取。" >&2
      fi
    fi
    if [[ -s "$shared_settings" ]]; then
      if ! jq -e 'type == "object"' "$shared_settings" >/dev/null 2>&1; then
        echo "WARNING: $shared_settings 不是 JSON 对象，跳过合并。" >&2
        failed=1
      else
        [[ -f "$settings_file" ]] || printf '{}\n' > "$settings_file"
        if jq -e . "$settings_file" >/dev/null 2>&1; then
          tmp="$(mktemp "$pi_expected/.settings.XXXXXX")"
          if jq -s '.[0] * .[1]' "$settings_file" "$shared_settings" > "$tmp" && mv "$tmp" "$settings_file"; then
            :
          else
            rm -f "$tmp"
            echo "WARNING: 合并 $shared_settings 到 $settings_file 失败。" >&2
            failed=1
          fi
        else
          echo "WARNING: $settings_file 不是有效 JSON，跳过合并 ${shared_settings}。" >&2
          failed=1
        fi
      fi
    fi

    # 信任容器内工作区（项目级 .pi/settings.json 才生效）
    if [[ -n "${PI_BOX_REPO:-}" ]]; then
      trust_file="$pi_expected/trust.json"
      [[ -f "$trust_file" ]] || printf '{}\n' > "$trust_file"
      if jq -e . "$trust_file" >/dev/null 2>&1; then
        tmp="$(mktemp "$pi_expected/.trust.XXXXXX")"
        if jq --arg repo "$PI_BOX_REPO" '.[$repo] = true' "$trust_file" > "$tmp" && mv "$tmp" "$trust_file"; then
          :
        else
          rm -f "$tmp"
          echo "WARNING: 无法更新 ${trust_file}。" >&2
          failed=1
        fi
      else
        echo "WARNING: $trust_file 不是有效 JSON，跳过信任写入。" >&2
        failed=1
      fi
    fi
  else
    echo "WARNING: 缺少 jq，跳过共享设置合并与 trust 写入。" >&2
    failed=1
  fi
fi

# ---- 7) ~/.zshrc：托管标记区分脚本生成与用户手写 ----
managed() { grep -q -e "$marker" -e "$legacy_marker" "$1" 2>/dev/null; }
if [[ -e "$zshrc_file" ]] && ! managed "$zshrc_file"; then
  echo "WARNING: $zshrc_file 已存在且不受本脚本托管，不覆盖；" >&2
  echo "         如需 history 能力，请手动在其中加一行：source \"$history_config\"" >&2
elif { [[ ! -e "$zshrc_file" ]] || managed "$zshrc_file"; } && \
     {
       echo "# $marker —— 由 /opt/pi-box/scripts/init-user-data.sh 生成，勿手改（重跑会覆盖）。"
       echo "# 容器全局 zsh 配置：history + 交互（提示符/别名/插件）+ 可选项目级配置。"
       echo "# 单一事实源：$history_config 与 ${interactive_config}。"
       echo "source \"$history_config\""
       echo "[[ -r \"$interactive_config\" ]] && source \"$interactive_config\""
       echo '# 全局共享环境变量（~/.pi-box-shared/env，宿主维护；存在才 source）'
       echo '[[ -r "$HOME/.pi-box-shared/env" ]] && source "$HOME/.pi-box-shared/env"'
       echo '# 项目级容器 zsh 配置（存在才 source）：<项目>/.pi-box/zshrc 与 <项目>/.pi-box/completions.zsh'
       echo 'if [ -n "${PI_BOX_REPO:-}" ]; then'
       echo '  if [ -f "$PI_BOX_REPO/.pi-box/zshrc" ]; then source "$PI_BOX_REPO/.pi-box/zshrc"; fi'
       echo '  if [ -f "$PI_BOX_REPO/.pi-box/completions.zsh" ]; then source "$PI_BOX_REPO/.pi-box/completions.zsh"; fi'
       echo 'fi'
     } > "$zshrc_file"; then
  :
else
  echo "ERROR: 写入 $zshrc_file 失败" >&2
  failed=1
fi

exit "$failed"
