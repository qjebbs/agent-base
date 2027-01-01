# 项目脚手架：程序部分（agent-base 维护，每次 init/up 强制覆盖为最新）vs 用户配置（项目自有，已存在不覆盖）。
# 前置条件：base_dir 已设置；模板在 $base_dir/templates/project。
# ---- 脚手架分两类：程序部分（agent-base 维护，强制升级） vs 用户配置（项目自有，不覆盖）----
# 程序部分：由 agent-base 维护，agent init 与 agent up 都直接覆盖为最新版（项目不要改）。
PROGRAM_FILES="
.agent/README.md
.agent/bootstrap.sh
.agent/up
.agent/shell
.agent/zsh/.agent-base.zshrc
.agent/zsh/.zprofile
"

scaffold_program() {
  local target="$1" tpl="$base_dir/templates/project" rel src dst
  # 旧版把 ZDOTDIR 放在 .vscode/shell：迁到 .agent/zsh。只搬不删：遇到目标已存在的文件保留两份并告警，
  # 旧目录只在搬空后 rmdir（绝不 rm -rf，避免误删用户自建文件/符号链接）。
  if [ -d "$target/.vscode/shell" ]; then
    mkdir -p "$target/.agent/zsh"
    for f in "$target/.vscode/shell"/* "$target/.vscode/shell"/.[!.]*; do
      [ -e "$f" ] || continue
      base="$(basename "$f")"
      dst="$target/.agent/zsh/$base"
      if [ -e "$dst" ]; then
        echo "WARNING: $dst 已存在，保留旧的 $f 不动（手动核对后再删 .vscode/shell）。" >&2
      else
        mv "$f" "$dst"
      fi
    done
    if rmdir "$target/.vscode/shell" 2>/dev/null; then
      echo "agent: 已把 ZDOTDIR 目录从 .vscode/shell 迁到 .agent/zsh（用户文件已保留）；请同步 .vscode/settings.json 里的 ZDOTDIR。" >&2
    else
      echo "WARNING: .vscode/shell 里还有未迁移/冲突的文件，目录暂时保留；核对后手动删除。" >&2
    fi
  fi
  for rel in $PROGRAM_FILES; do
    src="$tpl/$rel"
    dst="$target/$rel"
    mkdir -p "$(dirname "$dst")"
    cp "$src" "$dst"
    case "$rel" in
      .agent/up) chmod +x "$dst" ;;
    esac
  done
  # 已废弃的程序文件：down 已并入 agent CLI（`agent down`）
  if [ -e "$target/.agent/down" ]; then
    rm -f "$target/.agent/down"
    echo "agent: 已移除 $target/.agent/down（改用 agent down）。" >&2
  fi
}

# 用户配置：项目自有，已存在就跳过（保留项目改动）；只在缺失时生成。
scaffold_config() {
  local target="$1" tpl="$base_dir/templates/project" project rel src dst
  project="$(basename "$target")"
  for rel in \
    .agent/docker/Dockerfile .agent/docker/compose.yaml \
    .agent/docker/post-create.sh .agent/docker/ready.sh \
    .agent/docker/pi-plugins.conf; do
    src="$tpl/$rel"
    dst="$target/$rel"
    if [ -e "$dst" ]; then
      echo "WARNING: $dst 已存在，跳过。" >&2
      continue
    fi
    mkdir -p "$(dirname "$dst")"
    cp "$src" "$dst"
    case "$rel" in
      .agent/docker/post-create.sh|.agent/docker/ready.sh) chmod +x "$dst" ;;
    esac
  done

  # project.env：不存在才生成（含 PROJECT 替换）；已存在保留项目参数。
  dst="$target/.agent/docker/project.env"
  if [ -e "$dst" ]; then
    echo "WARNING: $dst 已存在，跳过。" >&2
  else
    mkdir -p "$(dirname "$dst")"
    sed "s/__PROJECT__/$project/g" "$tpl/.agent/docker/project.env" > "$dst"
  fi

  # .agent/zsh/.zshrc：项目自有配置；不存在则建模板，存在但没接 hook 时幂等追加。
  zshrc="$target/.agent/zsh/.zshrc"
  hook_line='[[ -f "${${(%):-%x}:A:h}/.agent-base.zshrc" ]] && source "${${(%):-%x}:A:h}/.agent-base.zshrc"'
  has_zshrc_hook() {
    # 只认非注释行里的 .agent-base.zshrc（注释里提到不算已接入）
    awk '!/^[[:space:]]*#/ && /\.agent-base\.zshrc/ { found = 1 } END { exit !found }' "$1"
  }
  if [ ! -e "$zshrc" ]; then
    mkdir -p "$(dirname "$zshrc")"
    cat > "$zshrc" <<EOF
# agent-base：接入项目关联 zsh 配置（接回全局配置、挂容器入口命令与项目补全）。
# 项目自有 zsh 配置写在这里；下面一行接入 agent-base 项目关联配置（勿删）。
$hook_line
EOF
  elif ! has_zshrc_hook "$zshrc"; then
    {
      printf '\n# agent-base：接入项目关联 zsh 配置（接回全局配置、挂容器入口命令与项目补全）。\n'
      printf '# 项目自有 zsh 配置写在这里；下面一行接入 agent-base 项目关联配置（勿删）。\n'
      printf '%s\n' "$hook_line"
    } >> "$zshrc"
  fi

  # .vscode/settings.json：项目自有；不存在则生成；已存在缺 ZDOTDIR/.agent/zsh 时尝试自动合并（保留其余设置）。
  settings="$target/.vscode/settings.json"
  if [ ! -e "$settings" ]; then
    mkdir -p "$(dirname "$settings")"
    cp "$tpl/.vscode/settings.json" "$settings"
  elif ! grep -q '\.agent/zsh' "$settings"; then
    merged=0
    if command -v jq >/dev/null 2>&1 && jq -e . "$settings" >/dev/null 2>&1; then
      tmp="$(mktemp "$settings.XXXXXX")"
      if jq --slurpfile t "$tpl/.vscode/settings.json" '. * $t[0]' "$settings" > "$tmp" 2>/dev/null && mv "$tmp" "$settings"; then
        merged=1
      else
        rm -f "$tmp"
      fi
    fi
    if [ "$merged" -eq 1 ]; then
      echo "agent: 已在 $settings 补上 ZDOTDIR → \${workspaceFolder}/.agent/zsh（原有设置保留）。" >&2
    elif grep -q 'ZDOTDIR' "$settings"; then
      echo "WARNING: $settings 里的 ZDOTDIR 未指向 \${workspaceFolder}/.agent/zsh，VS Code 终端不会加载项目 zsh 配置；请手动合并：" >&2
      sed 's/^/  /' "$tpl/.vscode/settings.json" >&2
    else
      echo "WARNING: $settings 里没有 ZDOTDIR，VS Code 集成终端不会加载项目 .agent/zsh/.zshrc（需要 jq 才能自动合并）；请手动合并：" >&2
      sed 's/^/  /' "$tpl/.vscode/settings.json" >&2
    fi
  fi
}

