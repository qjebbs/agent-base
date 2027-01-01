#!/usr/bin/env bash
# host/pibox：up（只确保就绪）/ zsh（进容器）/ down / update-tools 的调用编排（假 docker）
set -uo pipefail
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"

start_suite "host/pibox 容器生命周期（假 docker）"
start_tmp

cli="$repo_dir/host/pibox"
proj="$tests_tmp/proj"
home="$tests_tmp/home"
mkdir -p "$home"
bash "$cli" init "$proj" >/dev/null 2>&1

make_fake_docker "$tests_tmp/bin"
log="$tests_tmp/docker.log"
want_rev="$(bash -c ". '$repo_dir/scripts/lib/common.sh'; sha256_of '$repo_dir/image/Dockerfile'")"

# ---- 1) down → compose down ----
: > "$log"
env PATH="$tests_tmp/bin:$PATH" HOME="$home" PI_BOX_PROJECT_DIR="$proj" \
  FAKE_DOCKER_LOG="$log" bash "$cli" down >/dev/null 2>&1
assert_eq 0 "$?" "down 退出码 0"
assert_grep "compose -p proj-pi -f $proj/.pi-box/docker/compose.yaml down" "$log" "down 调 compose down"

# ---- 1b) up：只确保就绪，不进入容器 ----
: > "$log"
env PATH="$tests_tmp/bin:$PATH" HOME="$home" PI_BOX_PROJECT_DIR="$proj" \
  FAKE_DOCKER_LOG="$log" FAKE_RUNNING=false FAKE_TOOLS_CHECK=1 FAKE_READY=1 \
  bash "$cli" up >/dev/null 2>&1
assert_eq 0 "$?" "up 退出码 0"
assert_grep "compose -p proj-pi -f $proj/.pi-box/docker/compose.yaml up -d" "$log" "up 会拉起容器"
assert_grep "post-create.sh" "$log" "up 会跑初始化"
assert_not_grep "exec -it" "$log" "up 不进入容器"

# ---- 2) zsh（首次）：build 判定 + compose up + 工具检查 + 初始化 + 进容器 ----
: > "$log"
env PATH="$tests_tmp/bin:$PATH" HOME="$home" PI_BOX_PROJECT_DIR="$proj" \
  FAKE_DOCKER_LOG="$log" FAKE_RUNNING=false FAKE_TOOLS_CHECK=1 FAKE_READY=1 \
  bash "$cli" zsh echo hi >/dev/null 2>&1
assert_eq 0 "$?" "zsh 退出码 0"
assert_grep "docker build -t pi-box:1" "$log" "base Dockerfile 变更触发 build"
assert_grep "compose -p proj-pi -f $proj/.pi-box/docker/compose.yaml up -d" "$log" "容器未建时 compose up -d"
assert_grep "ensure-tools.sh --check" "$log" "先检查共享工具版本"
assert_grep "bash /opt/pi-box/scripts/ensure-tools.sh" "$log" "版本不齐时安装共享工具"
assert_grep "post-create.sh" "$log" "就绪检查失败时跑 post-create"
assert_grep "/bin/zsh -lc echo hi" "$log" "带命令时用 zsh -lc 执行"
# ---- 3) zsh（已在跑 + 已最新）：不重建、不 compose up、不初始化，但仍进入 ----
: > "$log"
env PATH="$tests_tmp/bin:$PATH" HOME="$home" PI_BOX_PROJECT_DIR="$proj" \
  FAKE_DOCKER_LOG="$log" FAKE_RUNNING=true FAKE_BASE_REV_LABEL="$want_rev" \
  FAKE_TOOLS_CHECK=0 FAKE_READY=0 \
  bash "$cli" zsh >/dev/null 2>&1
assert_eq 0 "$?" "zsh（无变更）退出码 0"
assert_not_grep "docker build" "$log" "base 未变更时不 build"
assert_not_grep " up -d" "$log" "容器在跑且镜像在时不 compose up"
assert_not_grep "ensure-tools.sh\"" "$log" "工具版本已齐时不重复安装"
assert_not_grep "post-create.sh" "$log" "已初始化时不重跑 post-create"
assert_grep "exec -it" "$log" "仍进入容器"

# ---- 4) up --build：强制重建（不进入容器）----
: > "$log"
env PATH="$tests_tmp/bin:$PATH" HOME="$home" PI_BOX_PROJECT_DIR="$proj" \
  FAKE_DOCKER_LOG="$log" FAKE_RUNNING=true FAKE_BASE_REV_LABEL="$want_rev" \
  FAKE_TOOLS_CHECK=0 FAKE_READY=0 \
  bash "$cli" up --build >/dev/null 2>&1
assert_grep "compose -p proj-pi -f $proj/.pi-box/docker/compose.yaml up -d --build" "$log" "--build 触发 compose up --build"

# ---- 5) up --init：强制重跑初始化（不进入容器）----
: > "$log"
env PATH="$tests_tmp/bin:$PATH" HOME="$home" PI_BOX_PROJECT_DIR="$proj" \
  FAKE_DOCKER_LOG="$log" FAKE_RUNNING=true FAKE_BASE_REV_LABEL="$want_rev" \
  FAKE_TOOLS_CHECK=0 FAKE_READY=0 \
  bash "$cli" up --init >/dev/null 2>&1
assert_grep "post-create.sh" "$log" "--init 强制跑 post-create"

# ---- 5b) zsh 不解析 up 旗标：--build 当命令传给容器，不触发重建 ----
: > "$log"
env PATH="$tests_tmp/bin:$PATH" HOME="$home" PI_BOX_PROJECT_DIR="$proj" \
  FAKE_DOCKER_LOG="$log" FAKE_RUNNING=true FAKE_BASE_REV_LABEL="$want_rev" \
  FAKE_TOOLS_CHECK=0 FAKE_READY=0 \
  bash "$cli" zsh --build >/dev/null 2>&1
assert_not_grep " up -d" "$log" "pibox zsh --build 不触发重建"
assert_grep "/bin/zsh -lc --build" "$log" "pibox zsh 把 --build 当作容器命令"

: > "$log"
env PATH="$tests_tmp/bin:$PATH" HOME="$home" PI_BOX_PROJECT_DIR="$proj" \
  FAKE_DOCKER_LOG="$log" FAKE_RUNNING=true FAKE_BASE_REV_LABEL="$want_rev" \
  bash "$cli" update-tools >/dev/null 2>&1
assert_eq 0 "$?" "update-tools 退出码 0"
assert_grep "bash /opt/pi-box/scripts/ensure-tools.sh" "$log" "update-tools 安装共享工具"
assert_not_grep " up -d" "$log" "update-tools 不重建/不拉起容器（已在跑）"

# ---- 7) docker 守护进程未运行 → 明确报错 ----
err="$(env PATH="$tests_tmp/bin:$PATH" HOME="$home" PI_BOX_PROJECT_DIR="$proj" \
  FAKE_DOCKER_LOG="$log" FAKE_DOCKER_INFO=fail \
  bash "$cli" up 2>&1 >/dev/null)"
printf '%s\n' "$err" > "$tests_tmp/err.txt"
assert_grep "docker 守护进程未运行" "$tests_tmp/err.txt" "docker 未运行时给出提示"

# ---- 8) up 时程序部分被强制刷新（即使直接调用 pibox up，不经 init）----
printf "# stale\n" > "$proj/.pi-box/setup"
: > "$log"
env PATH="$tests_tmp/bin:$PATH" HOME="$home" PI_BOX_PROJECT_DIR="$proj" \
  FAKE_DOCKER_LOG="$log" FAKE_RUNNING=true FAKE_BASE_REV_LABEL="$want_rev" \
  FAKE_TOOLS_CHECK=0 FAKE_READY=0 \
  bash "$cli" up >/dev/null 2>&1
assert_not_grep "# stale" "$proj/.pi-box/setup" "up 会强制刷新程序部分"

finish
