# 项目配置与前置检查：读取 .agent/docker/project.env、导出 compose 需要的变量、定位 compose 命令。
# 结果通过全局变量暴露给其它 lib：project_dir / PROJECT / CONTAINER / COMPOSE_PROJECT /
# PROJECT_IMAGE / BASE_IMAGE / REPO / ZDOTDIR / COMPOSE_FILE / SHARED_CONFIG_DIR / COMPOSE（数组）。

load_project_config() {
  project_dir="${AGENT_PROJECT_DIR:-$PWD}"
  project_dir="$(cd "$project_dir" && pwd)"
  local project_env="$project_dir/.agent/docker/project.env"
  if [ -f "$project_env" ]; then
    . "$project_env"
  fi

  PROJECT="${PROJECT:-$(basename "$project_dir")}"
  CONTAINER="${CONTAINER:-${PROJECT}-pi}"
  COMPOSE_PROJECT="${PROJECT}-pi"
  PROJECT_IMAGE="${PROJECT}-dev:latest"
  BASE_IMAGE="${BASE_IMAGE:-agent-base:1}"
  REPO="/workspaces/${PROJECT}"
  ZDOTDIR="$REPO/.agent/zsh"
  COMPOSE_FILE="$project_dir/.agent/docker/compose.yaml"
  SHARED_CONFIG_DIR="$HOME/.agent-shared"
  export PROJECT CONTAINER COMPOSE_PROJECT BASE_IMAGE REPO ZDOTDIR
  export OMLX_BASE_URL="${OMLX_BASE_URL:-}"
  export AGENT_PROJECT_DIR="$project_dir"
}

require_docker() {
  command -v docker >/dev/null 2>&1 || die "未找到 docker。请先安装并启动 Docker Desktop。"
  docker info >/dev/null 2>&1 || die "docker 守护进程未运行。请启动 Docker Desktop 后重试。"
  [ -f "$COMPOSE_FILE" ] || die "未找到 $COMPOSE_FILE（先用 agent init 或从模板复制）。"
}

resolve_compose() {
  if docker compose version >/dev/null 2>&1; then
    COMPOSE=(docker compose -p "$COMPOSE_PROJECT" -f "$COMPOSE_FILE")
  elif command -v docker-compose >/dev/null 2>&1; then
    COMPOSE=(docker-compose -p "$COMPOSE_PROJECT" -f "$COMPOSE_FILE")
  else
    die "未找到 docker compose（v2 插件或 v1 docker-compose 均可）。"
  fi
}

# 宿主共享配置目录兜底（命名卷由 compose 声明并创建，按项目隔离）
ensure_shared_config() {
  mkdir -p "$SHARED_CONFIG_DIR"
}
