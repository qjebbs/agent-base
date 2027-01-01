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
    have="$(docker image inspect -f '{{index .Config.Labels "agent-base.rev"}}' "$BASE_IMAGE" 2>/dev/null || true)"
  fi
  if [ "$have" = "$want" ]; then
    return 0
  fi
  old_id="$(docker image inspect -f '{{.Id}}' "$BASE_IMAGE" 2>/dev/null || true)"
  docker build -t "$BASE_IMAGE" --label "agent-base.rev=$want" \
    -f "$base_dir/image/Dockerfile" "$base_dir/image"
  new_id="$(docker image inspect -f '{{.Id}}' "$BASE_IMAGE")"
  if [ "$old_id" != "$new_id" ]; then
    BASE_CHANGED=1
  fi
}

project_image_exists() {
  docker image inspect "$PROJECT_IMAGE" >/dev/null 2>&1
}
