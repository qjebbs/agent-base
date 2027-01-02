# 容器运行期操作：exec 封装、工具升级、就绪检查/初始化、等 herdr、进容器。
# 前置条件：load_project_config / resolve_compose 已执行（CONTAINER / REPO / PROJECT / COMPOSE 就绪）。

init_docker_exec() {
  DOCKER_EXEC=(docker exec -e "PI_BOX_REPO=$REPO" -e "PI_BOX_PROJECT=$PROJECT")
  # 共享工具版本覆盖（~/.pi-box-shared/env 或 project.env 设置时传给容器内 ensure-tools）
  [ -z "${PI_VERSION+x}" ] || DOCKER_EXEC+=(-e "PI_VERSION=$PI_VERSION")
  [ -z "${HERDR_VERSION+x}" ] || DOCKER_EXEC+=(-e "HERDR_VERSION=$HERDR_VERSION")
}

container_running() {
  [ "$(docker inspect -f '{{.State.Running}}' "$CONTAINER" 2>/dev/null || echo missing)" = "true" ]
}

# herdr 里是否还有 pi agent 在跑（后台 agent 可能继续干活，自动停机时不能直接停容器）
container_has_pi_agent() {
  "${DOCKER_EXEC[@]}" "$CONTAINER" sh -c '
    command -v herdr >/dev/null 2>&1 || exit 1
    herdr agent list 2>/dev/null | jq -e '\''.result.agents | any(.agent == "pi")'\'' >/dev/null 2>&1
  ' >/dev/null 2>&1
}

# 共享工具卷里的 pi / herdr 版本跟随 versions.env：不一致时才安装（不重建镜像）
ensure_tools_in_container() {
  if "${DOCKER_EXEC[@]}" "$CONTAINER" bash /opt/pi-box/scripts/ensure-tools.sh --check >/dev/null 2>&1; then
    return 0
  fi
  "${DOCKER_EXEC[@]}" "$CONTAINER" bash /opt/pi-box/scripts/ensure-tools.sh
}

# 就绪检查（实测：pi 数据链接 + 初始化完成标记 + 项目 ready.sh）；不齐就重跑通用初始化
ensure_initialized() {
  local force_init="$1"
  if [ "$force_init" -eq 0 ] && \
     "${DOCKER_EXEC[@]}" "$CONTAINER" sh -c '
       [ -L "$HOME/.pi/agent" ] && [ -f "$HOME/.pi-box-init-done" ] || exit 1
       if [ -f "$PI_BOX_REPO/.pi-box/ready.sh" ]; then
         cd "$PI_BOX_REPO" && bash .pi-box/ready.sh
       fi
     ' 2>/dev/null; then
    return 0
  fi
  "${DOCKER_EXEC[@]}" "$CONTAINER" bash /opt/pi-box/scripts/post-create.sh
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

# 进容器：有参数时执行一条 zsh -lc 命令，否则进交互 zsh。
# 不用 exec（要等它结束后做会话回收/自动停机），退出码原样返回。
exec_container() {
  if [ "$#" -gt 0 ]; then
    docker exec -it -e "PI_BOX_REPO=$REPO" -e "PI_BOX_PROJECT=$PROJECT" \
      -w "$REPO" "$CONTAINER" /bin/zsh -lc "$*"
  else
    docker exec -it -e "PI_BOX_REPO=$REPO" -e "PI_BOX_PROJECT=$PROJECT" \
      -w "$REPO" "$CONTAINER" /bin/zsh
  fi
}
