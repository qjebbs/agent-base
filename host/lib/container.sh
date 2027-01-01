# 容器运行期操作：exec 封装、工具升级、就绪检查/初始化、等 herdr、进容器。
# 前置条件：load_project_config / resolve_compose 已执行（CONTAINER / REPO / PROJECT / ZDOTDIR / COMPOSE 就绪）。

init_docker_exec() {
  DOCKER_EXEC=(docker exec -e "AGENT_REPO=$REPO" -e "AGENT_PROJECT=$PROJECT")
}

container_running() {
  [ "$(docker inspect -f '{{.State.Running}}' "$CONTAINER" 2>/dev/null || echo missing)" = "true" ]
}

# 共享工具卷里的 pi / herdr 版本跟随 versions.env：不一致时才安装（不重建镜像）
ensure_tools_in_container() {
  if "${DOCKER_EXEC[@]}" "$CONTAINER" bash /opt/agent-base/scripts/ensure-tools.sh --check >/dev/null 2>&1; then
    return 0
  fi
  "${DOCKER_EXEC[@]}" "$CONTAINER" bash /opt/agent-base/scripts/ensure-tools.sh
}

# 就绪检查（实测：pi 数据链接 + 初始化完成标记 + 项目 ready.sh）；不齐就重跑通用初始化
ensure_initialized() {
  local force_init="$1"
  if [ "$force_init" -eq 0 ] && \
     "${DOCKER_EXEC[@]}" "$CONTAINER" sh -c '
       [ -L "$HOME/.pi/agent" ] && [ -f "$HOME/.agent-init-done" ] || exit 1
       if [ -f "$AGENT_REPO/.agent/docker/ready.sh" ]; then
         cd "$AGENT_REPO" && bash .agent/docker/ready.sh
       fi
     ' 2>/dev/null; then
    return 0
  fi
  "${DOCKER_EXEC[@]}" "$CONTAINER" bash /opt/agent-base/scripts/post-create.sh
}

# 等 herdr server 就绪（最多 15s，超时只告警不失败）
wait_herdr_ready() {
  if ! "${DOCKER_EXEC[@]}" "$CONTAINER" sh -c '
    command -v herdr >/dev/null 2>&1 || exit 0
    i=0
    while [ "$i" -lt 75 ]; do
      herdr status 2>/dev/null | grep -q "status: running" && exit 0
      sleep 0.2; i=$((i + 1))
    done
    exit 1
  ' 2>/dev/null; then
    warn "herdr server 未在 15s 内就绪（attach 可能失败，可重试或查 docker logs）。"
  fi
}

# 进容器：有参数时执行一条 zsh -lc 命令，否则进交互 zsh
exec_container() {
  if [ "$#" -gt 0 ]; then
    exec docker exec -it -e "AGENT_REPO=$REPO" -e "AGENT_PROJECT=$PROJECT" -e "ZDOTDIR=$ZDOTDIR" \
      -w "$REPO" "$CONTAINER" /bin/zsh -lc "$*"
  else
    exec docker exec -it -e "AGENT_REPO=$REPO" -e "AGENT_PROJECT=$PROJECT" -e "ZDOTDIR=$ZDOTDIR" \
      -w "$REPO" "$CONTAINER" /bin/zsh
  fi
}
