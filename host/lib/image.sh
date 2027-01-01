# 镜像构建链：base 镜像（Dockerfile 变了才重建，用 label 记 rev）、项目镜像存在性。

# base 镜像当前应有的 rev（image/Dockerfile 的 sha256）
base_rev() {
  sha256_of "$base_dir/image/Dockerfile"
}

# 确保 base 镜像存在且与 image/Dockerfile 同版本；重建且 ID 变化时设 BASE_CHANGED=1。
ensure_base_image() {
  local want have old_id new_id
  BASE_CHANGED=0
  want="$(base_rev)"
  have=""
  if docker image inspect "$BASE_IMAGE" >/dev/null 2>&1; then
    have="$(docker image inspect -f '{{index .Config.Labels "pi-box.rev"}}' "$BASE_IMAGE" 2>/dev/null || true)"
  fi
  if [ "$have" = "$want" ]; then
    return 0
  fi
  old_id="$(docker image inspect -f '{{.Id}}' "$BASE_IMAGE" 2>/dev/null || true)"
  docker build -t "$BASE_IMAGE" --label "pi-box.rev=$want" \
    -f "$base_dir/image/Dockerfile" "$base_dir/image"
  new_id="$(docker image inspect -f '{{.Id}}' "$BASE_IMAGE")"
  if [ "$old_id" != "$new_id" ]; then
    BASE_CHANGED=1
  fi
}

project_image_exists() {
  docker image inspect "$PROJECT_IMAGE" >/dev/null 2>&1
}

# 项目 compose 定义指纹（内置 compose + compose.extra.yml + 项目 Dockerfile 的 sha256）。
# 由 compose 注入到容器 label `pi-box.compose-rev`；变了（升级 pi-box 改了内置 compose、
# 或改了 extra/Dockerfile）就重建容器。
project_compose_rev() {
  local f sum=""
  for f in \
    "$COMPOSE_FILE" \
    "$project_dir/.pi-box/docker/Dockerfile" \
    "$COMPOSE_EXTRA_FILE"; do
    [ -f "$f" ] || continue
    sum="$sum$f:$(sha256_of "$f")
"
  done
  printf '%s' "$sum" | sha256_stdin
}

# compose 定义与容器上记录的不一致时返回 0（调用方据此 compose up -d 重建容器）。
# 容器不存在时也返回 0，让 compose up 兜底。
compose_files_changed() {
  local want have
  want="$(project_compose_rev)"
  have="$(docker inspect -f '{{index .Config.Labels "pi-box.compose-rev"}}' "$CONTAINER" 2>/dev/null || true)"
  [ -n "$have" ] && [ "$want" != "$have" ]
}

