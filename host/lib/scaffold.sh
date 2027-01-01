# 项目脚手架：程序部分（agent-base 维护，每次 init/up 强制覆盖为最新）vs 用户配置（项目自有，已存在不覆盖）。
# 前置条件：base_dir 已设置；模板在 $base_dir/templates/project。
PROGRAM_FILES="
.agent/README.md
.agent/bootstrap.sh
.agent/up
"

# 旧版把项目 zsh 配置放在独立目录（.vscode/shell 或 .agent/zsh）：现在统一放 .agent/zshrc。
# 迁移：项目自有 .zshrc → .agent/zshrc（容器 ~/.zshrc 会自动 source 它）；程序文件直接删除；
# 其余文件保留原位并告警，目录搬空才 rmdir（绝不 rm -rf）。
migrate_legacy_zshdir() {
  local target="$1" dir f base leftover
  for dir in "$target/.vscode/shell" "$target/.agent/zsh"; do
    [ -d "$dir" ] || continue
    if [ -f "$dir/.zshrc" ]; then
      if [ ! -e "$target/.agent/zshrc" ]; then
        mv "$dir/.zshrc" "$target/.agent/zshrc"
        echo "agent: 已把旧 zsh 配置 $dir/.zshrc 迁到 .agent/zshrc（容器 ~/.zshrc 会自动 source 它）。" >&2
      else
        echo "WARNING: $target/.agent/zshrc 已存在，保留旧的 $dir/.zshrc 不动（核对后请手动删除 $dir）。" >&2
      fi
    fi
    # agent-base 生成过的程序文件：直接清理
    rm -f "$dir/.agent-base.zshrc" "$dir/.zprofile"
    leftover=""
    for f in "$dir"/* "$dir"/.[!.]*; do
      [ -e "$f" ] || continue
      leftover="$leftover $(basename "$f")"
    done
    if [ -z "$leftover" ]; then
      rmdir "$dir" 2>/dev/null && echo "agent: 已移除旧 shell 配置目录 $dir（容器配置见 .agent/zshrc）。" >&2
    else
      echo "WARNING: $dir 里还有未迁移/冲突的文件:$leftover；不再使用，核对后可手动删除。" >&2
    fi
  done
}

scaffold_program() {
  local target="$1" tpl="$base_dir/templates/project" rel src dst
  migrate_legacy_zshdir "$target"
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
}
