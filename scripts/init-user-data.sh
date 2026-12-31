#!/usr/bin/env bash
# 初始化用户数据（开发容器）：把容器里的用户数据与模型配置接到卷上。
#
#   1) 项目卷 ~/.agent-data/{pi-agent,zsh-history,ssh}：符号链接 ~/.pi/agent、~/.ssh、
#      ~/.zsh_history。非空真实目录拒绝覆盖（--force 仅限卷侧对应目录为空时移入）；
#      ~/.ssh 卷侧目录收紧 700（ssh 对权限敏感）。
#   2) 共享配置目录 ~/.agent-shared（宿主 ~/.agent-shared 挂入）：auth.json / models.json /
#      vision.json 软链进 ~/.pi/agent（模型配置所有项目共用一份）；models-store.json 是 pi
#      运行时缓存，留在各项目卷本地（不共享，避免宿主 bind 写入/锁问题）。
#      settings.shared.json 里的模型键合并进项目 settings.json（共享键覆盖同名键，packages
#      等仍项目独立）；首次共享没有该文件时从项目 settings.json 提取模型键建它。
#   3) ~/.zshrc：生成/刷新（托管标记），source 同目录 zsh-history.zsh 与 zsh-interactive.zsh。
#   4) $AGENT_REPO 写入 ~/.pi/agent/trust.json（容器内工作区默认受信任，项目级 .pi/settings.json 生效）。
#
# 用法：bash init-user-data.sh [--force]
# 退出码：0 成功；1 有失败/告警（卷未挂载、拒绝覆盖、目标不可写等）。
set -euo pipefail

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
history_config="$script_dir/zsh-history.zsh"
interactive_config="$script_dir/zsh-interactive.zsh"
user_data_dir="${AGENT_USER_DATA_DIR:-$HOME/.agent-data}"
shared_dir="${AGENT_SHARED_DIR:-$HOME/.agent-shared}"
pi_agent_dir="${PI_CODING_AGENT_DIR:-$HOME/.pi/agent}"
ssh_dir="$HOME/.ssh"
zsh_history_file="$HOME/.zsh_history"
zsh_history_target="$user_data_dir/zsh-history/zsh_history"
zshrc_file="$HOME/.zshrc"
marker="agent:init-user-data"
force=0
if [[ "${1:-}" == "--force" ]]; then force=1; fi
failed=0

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
if [[ -L "$pi_agent_dir" ]]; then
  pi_link="$(readlink "$pi_agent_dir")"
  if [[ "$pi_link" != "$pi_expected" ]]; then
    echo "WARNING: $pi_agent_dir 指向 $pi_link（非 $pi_expected），保持不动。" >&2
    failed=1
  elif [[ ! -w "$pi_expected" ]]; then
    echo "WARNING: $pi_agent_dir -> $pi_expected 但目标不可写（查卷属主/chown）。" >&2
    failed=1
  fi
elif [[ -e "$pi_agent_dir" ]]; then
  if [[ -d "$pi_agent_dir" ]] && [[ -z "$(ls -A "$pi_agent_dir")" ]]; then
    rmdir "$pi_agent_dir"
    ln -s "$pi_expected" "$pi_agent_dir"
  elif (( force )) && [[ -d "$pi_agent_dir" ]] && [[ -z "$(ls -A "$pi_expected")" ]]; then
    cp -a "$pi_agent_dir/." "$pi_expected/"
    rm -rf "$pi_agent_dir"
    ln -s "$pi_expected" "$pi_agent_dir"
  else
    echo "WARNING: $pi_agent_dir 是非符号链接的非空真实存在——不覆盖。" >&2
    echo "         确认内容可弃后 rm -rf $pi_agent_dir 再重跑，或 --force（卷侧 pi-agent 为空时移入卷）。" >&2
    if [[ $force -eq 1 ]]; then
      echo "         （--force 被忽略：卷侧 pi-agent 非空，不允许移动。）" >&2
    fi
    failed=1
  fi
else
  ln -s "$pi_expected" "$pi_agent_dir"
fi

# ---- 4) ~/.zsh_history 符号链接 ----
if [[ -L "$zsh_history_file" ]]; then
  zsh_link="$(readlink "$zsh_history_file")"
  if [[ "$zsh_link" != "$zsh_history_target" ]]; then
    echo "WARNING: $zsh_history_file 指向 $zsh_link（非 $zsh_history_target），保持不动。" >&2
    failed=1
  elif [[ ! -e "$zsh_history_target" ]]; then
    touch "$zsh_history_target" 2>/dev/null || {
      echo "WARNING: $zsh_history_file -> $zsh_history_target 但目标不存在且无法创建。" >&2
      failed=1
    }
  elif [[ ! -w "$zsh_history_target" ]]; then
    echo "WARNING: $zsh_history_file -> $zsh_history_target 但目标不可写。" >&2
    failed=1
  fi
elif [[ -e "$zsh_history_file" ]]; then
  echo "WARNING: $zsh_history_file 是普通文件——历史在容器 overlay 层，重建会丢。" >&2
  echo "         如历史内容不重要：rm $zsh_history_file 后重跑本脚本切换到卷持久化。" >&2
  failed=1
else
  if touch "$zsh_history_target" 2>/dev/null; then
    ln -s "$zsh_history_target" "$zsh_history_file"
  else
    echo "WARNING: 无法创建 $zsh_history_target（目录不可写？）；跳过链接。" >&2
    failed=1
  fi
fi

# ---- 5) ~/.ssh 符号链接（与 ~/.pi/agent 同一逻辑；卷侧目录收紧 700）----
ssh_expected="$user_data_dir/ssh"
mkdir -p "$(dirname "$ssh_dir")"
if [[ -L "$ssh_dir" ]]; then
  ssh_link="$(readlink "$ssh_dir")"
  if [[ "$ssh_link" != "$ssh_expected" ]]; then
    echo "WARNING: $ssh_dir 指向 $ssh_link（非 $ssh_expected），保持不动。" >&2
    failed=1
  elif [[ ! -w "$ssh_expected" ]]; then
    echo "WARNING: $ssh_dir -> $ssh_expected 但目标不可写（查卷属主/chown）。" >&2
    failed=1
  else
    chmod 700 "$ssh_expected" 2>/dev/null || echo "WARNING: 无法收紧 $ssh_expected 为 700。" >&2
  fi
elif [[ -e "$ssh_dir" ]]; then
  if [[ -d "$ssh_dir" ]] && [[ -z "$(ls -A "$ssh_dir")" ]]; then
    rmdir "$ssh_dir"
    ln -s "$ssh_expected" "$ssh_dir"
    chmod 700 "$ssh_expected" 2>/dev/null
  elif (( force )) && [[ -d "$ssh_dir" ]] && [[ -z "$(ls -A "$ssh_expected")" ]]; then
    cp -a "$ssh_dir/." "$ssh_expected/"
    rm -rf "$ssh_dir"
    ln -s "$ssh_expected" "$ssh_dir"
    chmod 700 "$ssh_expected" 2>/dev/null
  else
    echo "WARNING: $ssh_dir 是非符号链接的非空真实存在——不覆盖。" >&2
    echo "         确认内容可弃后 rm -rf $ssh_dir 再重跑，或 --force（卷侧 ssh 为空时移入卷）。" >&2
    if [[ $force -eq 1 ]]; then
      echo "         （--force 被忽略：卷侧 ssh 非空，不允许移动。）" >&2
    fi
    failed=1
  fi
else
  ln -s "$ssh_expected" "$ssh_dir"
  chmod 700 "$ssh_expected" 2>/dev/null
fi

# ---- 6) 共享模型配置（~/.agent-shared，宿主 ~/.agent-shared 挂入）----
if [[ ! -d "$shared_dir" ]]; then
  echo "WARNING: 共享配置目录 $shared_dir 不存在——模型配置不共享（compose 应挂载宿主 ~/.agent-shared）。" >&2
  failed=1
else
  for f in auth.json models.json vision.json; do
    local_f="$pi_expected/$f"
    shared_f="$shared_dir/$f"
    # 首次：项目卷里的真实文件迁入共享
    if [[ -f "$local_f" && ! -L "$local_f" && ! -s "$shared_f" ]]; then
      if ! mv "$local_f" "$shared_f" 2>/dev/null; then
        echo "WARNING: 无法把 $local_f 迁入共享目录 $shared_f。" >&2
        failed=1
        continue
      fi
    fi
    # 共享缺文件时给安全空模板（vision.json 不预建；pi 写入会创建目标）
    if [[ ! -e "$shared_f" ]]; then
      case "$f" in
        auth.json) printf '{}\n' > "$shared_f" 2>/dev/null || { echo "WARNING: 无法创建 $shared_f。" >&2; failed=1; } ;;
        models.json) printf '{"providers":{}}\n' > "$shared_f" 2>/dev/null || { echo "WARNING: 无法创建 $shared_f。" >&2; failed=1; } ;;
        vision.json) ;;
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
        echo "WARNING: $local_f 指向 $link（非 $shared_f），保持不动。" >&2
        failed=1
      fi
    elif [[ ! -e "$local_f" ]]; then
      ln -s "$shared_f" "$local_f"
    fi
  done
  chmod u+rwx "$shared_dir" 2>/dev/null || true
  for f in auth.json models.json vision.json; do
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
            echo "WARNING: 无法写入 $shared_settings。" >&2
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
          echo "WARNING: $settings_file 不是有效 JSON，跳过合并 $shared_settings。" >&2
          failed=1
        fi
      fi
    fi

    # 信任容器内工作区（项目级 .pi/settings.json 才生效）
    if [[ -n "${AGENT_REPO:-}" ]]; then
      trust_file="$pi_expected/trust.json"
      [[ -f "$trust_file" ]] || printf '{}\n' > "$trust_file"
      if jq -e . "$trust_file" >/dev/null 2>&1; then
        tmp="$(mktemp "$pi_expected/.trust.XXXXXX")"
        if jq --arg repo "$AGENT_REPO" '.[$repo] = true' "$trust_file" > "$tmp" && mv "$tmp" "$trust_file"; then
          :
        else
          rm -f "$tmp"
          echo "WARNING: 无法更新 $trust_file。" >&2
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
managed() { grep -q "$marker" "$1" 2>/dev/null; }
if [[ -e "$zshrc_file" ]] && ! managed "$zshrc_file"; then
  echo "WARNING: $zshrc_file 已存在且不受本脚本托管，不覆盖；" >&2
  echo "         如需 history 能力，请手动在其中加一行：source \"$history_config\"" >&2
elif { [[ ! -e "$zshrc_file" ]] || managed "$zshrc_file"; } && \
     {
       echo "# $marker —— 由 /opt/agent-base/scripts/init-user-data.sh 生成，勿手改（重跑会覆盖）。"
       echo "# 容器全局 zsh 配置：history + 交互（提示符/别名/插件）；单一事实源：$history_config 与 $interactive_config。"
       echo "source \"$history_config\""
       echo "[[ -r \"$interactive_config\" ]] && source \"$interactive_config\""
     } > "$zshrc_file"; then
  :
else
  echo "ERROR: 写入 $zshrc_file 失败" >&2
  failed=1
fi

exit "$failed"
