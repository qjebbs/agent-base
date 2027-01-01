# 子命令实现：init / up / down / update-tools。
# 前置条件：已 source common.sh config.sh image.sh container.sh scaffold.sh，且 base_dir 已设置。

# init [目录]：程序部分强制覆盖 + 用户配置缺失则生成（不依赖 docker）
cmd_init() {
  local target="${1:-$PWD}"
  mkdir -p "$target"
  target="$(cd "$target" && pwd)"
  scaffold_program "$target"
  scaffold_config "$target"
}

# down：停止并删除容器（卷保留）
cmd_down() {
  load_project_config
  require_docker
  resolve_compose
  exec "${COMPOSE[@]}" down
}

# update-tools：只更新共享工具卷里的 pi / herdr，不重建镜像
cmd_update_tools() {
  load_project_config
  scaffold_program "$project_dir"
  require_docker
  resolve_compose
  init_docker_exec
  ensure_base_image
  ensure_shared_config
  container_running || "${COMPOSE[@]}" up -d
  "${DOCKER_EXEC[@]}" "$CONTAINER" bash /opt/agent-base/scripts/ensure-tools.sh
}

# up [--build|--rebuild] [--init] [命令...]：确保镜像/容器/初始化，再进 zsh 或执行命令
cmd_up() {
  local force_build=0 force_init=0 need_build=0

  load_project_config
  # 程序部分（.agent/up、shell、bootstrap.sh、README.md、.agent/zsh/.agent-base.zshrc/.zprofile）
  # 每次 up 都强制覆盖为当前 agent-base 的最新版；用户配置（.agent/docker/*、.zshrc、settings.json）不动。
  scaffold_program "$project_dir"
  require_docker
  resolve_compose
  init_docker_exec

  while [ "$#" -gt 0 ]; do
    case "$1" in
      --build|--rebuild) force_build=1; shift ;;
      --init) force_init=1; shift ;;
      *) break ;;
    esac
  done

  ensure_base_image

  if [ "$force_build" -eq 1 ] || [ "$BASE_CHANGED" -eq 1 ]; then need_build=1; fi
  if ! project_image_exists; then need_build=1; fi

  if [ "$force_build" -eq 0 ] && [ "$BASE_CHANGED" -eq 0 ] && container_running; then
    :
  else
    ensure_shared_config
    if [ "$need_build" -eq 1 ]; then
      "${COMPOSE[@]}" up -d --build
    else
      "${COMPOSE[@]}" up -d
    fi
  fi

  ensure_tools_in_container
  ensure_initialized "$force_init"
  wait_herdr_ready
  exec_container ${1+"$@"}
}
