# 项目脚手架：程序部分（pi-box 维护，每次 init/up 强制覆盖为最新）vs 用户配置（项目自有，已存在不覆盖）。
# 前置条件：base_dir 已设置；模板在 $base_dir/templates/project。
PROGRAM_FILES="
.pi-box/README.md
.pi-box/setup
"

scaffold_program() {
  local target="$1" tpl="$base_dir/templates/project" rel src dst
  for rel in $PROGRAM_FILES; do
    src="$tpl/$rel"
    dst="$target/$rel"
    mkdir -p "$(dirname "$dst")"
    cp "$src" "$dst"
    case "$rel" in
      .pi-box/setup) chmod +x "$dst" ;;
    esac
  done
  scaffold_project_env_notes "$target"
  scaffold_shared_env_notes
}

# 把模板里新增的可选项（仅注释形式）补进已有文件：
# 用户已有同名 key（无论生效还是注释）就跳过，不覆盖任何已有配置；只影响演示文本，不改生效值。
# 追加的 key 列表写入全局 OPTION_NOTES_ADDED（空=无新增）。
append_template_option_notes() { # <dst> <tpl>
  local dst="$1" tpl="$2" line rest key added=""
  OPTION_NOTES_ADDED=""
  [ -f "$dst" ] && [ -f "$tpl" ] || return 0
  while IFS= read -r line || [ -n "$line" ]; do
    case "$line" in
      \#*) : ;;
      *) continue ;;
    esac
    rest="${line#\#}"
    rest="${rest#"${rest%%[![:space:]]*}"}"
    key="${rest%%=*}"
    [ "$key" != "$rest" ] || continue
    case "$key" in
      ''|*[!A-Za-z0-9_]*) continue ;;
    esac
    if grep -Eq "^[[:space:]]*(#[[:space:]]*)?${key}=" "$dst"; then
      continue
    fi
    if [ -z "$added" ]; then
      # 文件非空时：若结尾没有换行先补一个（避免追加内容粘在最后一行后面），再空一行分隔
      if [ -s "$dst" ]; then
        [ -z "$(tail -c 1 "$dst" 2>/dev/null)" ] || printf '\n' >> "$dst"
        printf '\n' >> "$dst"
      fi
      printf '# ---- pi-box 新增可选项（自动追加；取消注释即可生效）----\n' >> "$dst"
    fi
    printf '%s\n' "$line" >> "$dst"
    added="${added} ${key}"
  done < "$tpl"
  OPTION_NOTES_ADDED="$added"
  return 0
}

# 把模板里新增的可选项（仅注释形式）补进已有的 .pi-box/project.env。
# 这样升级 pi-box 后用户会在 stderr 收到提示，且 git diff 里能看到新增可选项。
scaffold_project_env_notes() {
  local target="$1"
  append_template_option_notes "$target/.pi-box/project.env" \
    "$base_dir/templates/project/.pi-box/project.env"
  if [ -n "$OPTION_NOTES_ADDED" ]; then
    printf '提示：.pi-box/project.env 已追加新增可选项注释：%s（取消注释即可生效）\n' "$OPTION_NOTES_ADDED" >&2
  fi
  return 0
}

# 全局共享 env（~/.pi-box-shared/env）同理：升级 pi-box 后新增的全局可选项
# 以注释形式补进已有文件（不覆盖任何已有配置，不改生效值）。
scaffold_shared_env_notes() {
  local shared_dir="${SHARED_CONFIG_DIR:-$HOME/.pi-box-shared}"
  append_template_option_notes "$shared_dir/env" "$base_dir/templates/shared/env"
  if [ -n "$OPTION_NOTES_ADDED" ]; then
    printf '提示：%s/env 已追加新增可选项注释：%s（取消注释即可生效）\n' \
      "$shared_dir" "$OPTION_NOTES_ADDED" >&2
  fi
  return 0
}

# 用户配置：项目自有，已存在就跳过（保留项目改动）；只在缺失时生成。
scaffold_config() {
  local target="$1" tpl="$base_dir/templates/project" project rel src dst
  project="$(basename "$target")"
  for rel in \
    .pi-box/Dockerfile .pi-box/compose.extra.yml \
    .pi-box/post-create.sh .pi-box/ready.sh \
    .pi-box/pi-plugins.conf; do
    src="$tpl/$rel"
    dst="$target/$rel"
    if [ -e "$dst" ]; then
      echo "WARNING: $dst 已存在，跳过。" >&2
      continue
    fi
    mkdir -p "$(dirname "$dst")"
    cp "$src" "$dst"
    case "$rel" in
      .pi-box/post-create.sh|.pi-box/ready.sh) chmod +x "$dst" ;;
    esac
  done

  # project.env：不存在才生成（含 PROJECT 替换）；已存在保留项目参数。
  dst="$target/.pi-box/project.env"
  if [ -e "$dst" ]; then
    echo "WARNING: $dst 已存在，跳过。" >&2
  else
    mkdir -p "$(dirname "$dst")"
    sed "s/__PROJECT__/$project/g" "$tpl/.pi-box/project.env" > "$dst"
  fi
  scaffold_project_env_notes "$target"
}
