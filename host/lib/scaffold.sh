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
}

# 用户配置：项目自有，已存在就跳过（保留项目改动）；只在缺失时生成。
scaffold_config() {
  local target="$1" tpl="$base_dir/templates/project" project rel src dst
  project="$(basename "$target")"
  for rel in \
    .pi-box/docker/Dockerfile .pi-box/docker/compose.extra.yml \
    .pi-box/docker/post-create.sh .pi-box/docker/ready.sh \
    .pi-box/docker/pi-plugins.conf; do
    src="$tpl/$rel"
    dst="$target/$rel"
    if [ -e "$dst" ]; then
      echo "WARNING: $dst 已存在，跳过。" >&2
      continue
    fi
    mkdir -p "$(dirname "$dst")"
    cp "$src" "$dst"
    case "$rel" in
      .pi-box/docker/post-create.sh|.pi-box/docker/ready.sh) chmod +x "$dst" ;;
    esac
  done

  # project.env：不存在才生成（含 PROJECT 替换）；已存在保留项目参数。
  dst="$target/.pi-box/docker/project.env"
  if [ -e "$dst" ]; then
    echo "WARNING: $dst 已存在，跳过。" >&2
  else
    mkdir -p "$(dirname "$dst")"
    sed "s/__PROJECT__/$project/g" "$tpl/.pi-box/docker/project.env" > "$dst"
  fi
}
