#!/usr/bin/env bash
# host 自动停机：会话租约 + 最后一个会话退出后 stop 容器 + herdr 后台 pi 保活 + 空闲阈值（假 docker）
set -uo pipefail
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"

start_suite "host：按需运行 / 退出自动停容器（假 docker）"
start_tmp

cli="$repo_dir/host/pibox"
proj="$tests_tmp/proj"
home="$tests_tmp/home"
run_dir="$tests_tmp/run"
mkdir -p "$home"
env HOME="$home" bash "$cli" init "$proj" >/dev/null 2>&1

make_fake_docker "$tests_tmp/bin"
log="$tests_tmp/docker.log"
pi_file="$tests_tmp/herdr-pi-active"
want_rev="$(bash -c ". '$repo_dir/scripts/lib/common.sh'; sha256_of '$repo_dir/image/Dockerfile'")"
want_crev="$(bash -c "
  . '$repo_dir/scripts/lib/common.sh'
  sum=''
  for f in '$repo_dir/host/compose/compose.yaml' '$proj/.pi-box/Dockerfile' '$proj/.pi-box/compose.extra.yml'; do
    [ -f \"\$f\" ] || continue
    sum=\"\$sum\$f:\$(sha256_of \"\$f\")
\"
  done
  printf '%s' \"\$sum\" | sha256_stdin
")"

stop_needle="compose -p proj-pi -f $repo_dir/host/compose/compose.yaml -f $proj/.pi-box/compose.extra.yml stop"

# 以“容器已在跑 + 已最新”进入，避免 up/初始化噪声；后台 reaper 轮询加快、空闲阈值调小
run_zsh() { # <extra env...> -- <zsh 参数...>
  local extra=()
  while [ "$#" -gt 0 ] && [ "$1" != "--" ]; do extra+=("$1"); shift; done
  [ "${1:-}" = "--" ] && shift
  env PATH="$tests_tmp/bin:$PATH" HOME="$home" PI_BOX_PROJECT_DIR="$proj" \
    PI_BOX_RUN_DIR="$run_dir" FAKE_DOCKER_LOG="$log" FAKE_RUNNING=true \
    FAKE_BASE_REV_LABEL="$want_rev" FAKE_COMPOSE_REV_LABEL="$want_crev" \
    FAKE_TOOLS_CHECK=0 FAKE_READY=0 FAKE_PI_AGENT_FILE="$pi_file" \
    PI_BOX_LEASE_POLL=0.1 PI_BOX_PI_POLL=1 \
    ${extra[@]+"${extra[@]}"} \
    bash "$cli" zsh "$@" >/dev/null 2>&1
}

run_up() {
  env PATH="$tests_tmp/bin:$PATH" HOME="$home" PI_BOX_PROJECT_DIR="$proj" \
    PI_BOX_RUN_DIR="$run_dir" FAKE_DOCKER_LOG="$log" FAKE_RUNNING=true \
    FAKE_BASE_REV_LABEL="$want_rev" FAKE_COMPOSE_REV_LABEL="$want_crev" \
    FAKE_TOOLS_CHECK=0 FAKE_READY=0 FAKE_PI_AGENT_FILE="$pi_file" \
    PI_BOX_LEASE_POLL=0.1 PI_BOX_PI_POLL=1 \
    bash "$cli" up "$@" >/dev/null 2>&1
}

wait_grep() { # <needle> <file> [最多轮数（0.2s/轮）]
  local needle="$1" f="$2" max="${3:-50}" i=0
  while [ "$i" -lt "$max" ]; do
    grep -qF -- "$needle" "$f" 2>/dev/null && return 0
    sleep 0.2
    i=$((i + 1))
  done
  return 1
}

wait_reaper_gone() {
  local pidfile="$run_dir/proj/reaper.pid" i=0
  while [ -f "$pidfile" ] && [ "$i" -lt 50 ]; do
    sleep 0.1
    i=$((i + 1))
  done
}

# ---- 1) 最后一个会话退出且 herdr 无后台 pi → 立即 stop 容器 ----
rm -f "$pi_file"
: > "$log"
run_zsh -- echo hi
assert_eq 0 "$?" "zsh 退出码 0"
if wait_grep "$stop_needle" "$log"; then
  pass "最后一个会话退出后自动 compose stop 容器"
else
  fail "最后一个会话退出后自动 compose stop 容器" "$(cat "$log" 2>/dev/null)"
fi
wait_reaper_gone

# ---- 2) 两个会话并存：先退出的不停容器，最后一个退出才停 ----
: > "$log"
run_zsh FAKE_EXEC_SLEEP=1.5 -- echo long &
first_pid=$!
sleep 0.4
run_zsh -- echo short
assert_eq 0 "$?" "第二个会话退出码 0"
sleep 0.4
assert_not_grep "$stop_needle" "$log" "仍有其它会话租约时不停止容器"
wait "$first_pid" 2>/dev/null
assert_eq 0 "$?" "第一个会话退出码 0"
if wait_grep "$stop_needle" "$log"; then
  pass "最后一个会话退出后自动停容器（并发场景）"
else
  fail "最后一个会话退出后自动停容器（并发场景）" "$(cat "$log" 2>/dev/null)"
fi
wait_reaper_gone

# ---- 3) herdr 里还有 pi 在跑：保持容器运行；pi 退出后空闲阈值到才停 ----
: > "$pi_file"
: > "$log"
run_zsh -- echo hi
sleep 1.2
assert_not_grep "$stop_needle" "$log" "herdr 后台 pi 在跑时不停容器（即使宿主会话已退出）"
rm -f "$pi_file"
if wait_grep "$stop_needle" "$log" 60; then
  pass "herdr 后台 pi 退出后自动停容器"
else
  fail "herdr 后台 pi 退出后自动停容器" "$(cat "$log" 2>/dev/null)"
fi
wait_reaper_gone

# ---- 4) 残留租约（宿主进程已死）不阻塞停机，并被清理 ----
stale="$run_dir/proj/sessions/999999-stale"
mkdir -p "$run_dir/proj/sessions"
printf '999999\n' > "$stale"
: > "$log"
run_zsh -- echo hi
if wait_grep "$stop_needle" "$log"; then
  pass "残留租约不阻塞自动停机"
else
  fail "残留租约不阻塞自动停机" "$(cat "$log" 2>/dev/null)"
fi
assert_no_file "$stale" "清理宿主已不存在的残留租约文件"
wait_reaper_gone

# ---- 5) PI_BOX_AUTO_STOP=0：退出后不停容器（保留常驻语义）----
: > "$log"
run_zsh PI_BOX_AUTO_STOP=0 -- echo hi
sleep 0.6
assert_not_grep "$stop_needle" "$log" "PI_BOX_AUTO_STOP=0 时退出不停容器"

# ---- 6) 可选宽限：PI_BOX_IDLE_STOP>0 时，up 后等空闲阈值再停 ----
: > "$log"
env PATH="$tests_tmp/bin:$PATH" HOME="$home" PI_BOX_PROJECT_DIR="$proj" \
  PI_BOX_RUN_DIR="$run_dir" FAKE_DOCKER_LOG="$log" FAKE_RUNNING=true \
  FAKE_BASE_REV_LABEL="$want_rev" FAKE_COMPOSE_REV_LABEL="$want_crev" \
  FAKE_TOOLS_CHECK=0 FAKE_READY=0 FAKE_PI_AGENT_FILE="$pi_file" \
  PI_BOX_LEASE_POLL=0.1 PI_BOX_PI_POLL=1 PI_BOX_IDLE_STOP=2 \
  bash "$cli" up >/dev/null 2>&1
assert_eq 0 "$?" "up 退出码 0"
sleep 0.4
assert_not_grep "$stop_needle" "$log" "PI_BOX_IDLE_STOP=2：up 后立即不停（先给空闲宽限）"
if wait_grep "$stop_needle" "$log" 40; then
  pass "PI_BOX_IDLE_STOP=2：up 后无人使用，空闲阈值到自动停容器"
else
  fail "PI_BOX_IDLE_STOP=2：up 后无人使用，空闲阈值到自动停容器" "$(cat "$log" 2>/dev/null)"
fi
wait_reaper_gone

# ---- 7) PI_BOX_IDLE_STOP>0：语义统一——会话退出也等空闲阈值再停 ----
: > "$log"
run_zsh PI_BOX_IDLE_STOP=2 -- echo hi
sleep 0.5
assert_not_grep "$stop_needle" "$log" "PI_BOX_IDLE_STOP=2：会话退出后先等空闲阈值"
if wait_grep "$stop_needle" "$log" 40; then
  pass "PI_BOX_IDLE_STOP=2：会话退出后空闲阈值到自动停"
else
  fail "PI_BOX_IDLE_STOP=2：会话退出后空闲阈值到自动停" "$(cat "$log" 2>/dev/null)"
fi
wait_reaper_gone

# ---- 8) 默认（PI_BOX_IDLE_STOP 未设 = 0）：pibox up 后无会话无 pi 立即停 ----
: > "$log"
env PATH="$tests_tmp/bin:$PATH" HOME="$home" PI_BOX_PROJECT_DIR="$proj" \
  PI_BOX_RUN_DIR="$run_dir" FAKE_DOCKER_LOG="$log" FAKE_RUNNING=true \
  FAKE_BASE_REV_LABEL="$want_rev" FAKE_COMPOSE_REV_LABEL="$want_crev" \
  FAKE_TOOLS_CHECK=0 FAKE_READY=0 FAKE_PI_AGENT_FILE="$pi_file" \
  PI_BOX_LEASE_POLL=0.1 PI_BOX_PI_POLL=1 \
  bash "$cli" up >/dev/null 2>&1
assert_eq 0 "$?" "up（默认空闲 0）退出码 0"
if wait_grep "$stop_needle" "$log" 30; then
  pass "默认空闲 0：up 后无会话无 pi 立即自动停容器"
else
  fail "默认空闲 0：up 后无会话无 pi 立即自动停容器" "$(cat "$log" 2>/dev/null)"
fi
wait_reaper_gone

# ---- 9) .pi-box/project.env 里的自动停机变量会 export 给 CLI/reaper ----
printf '\nPI_BOX_AUTO_STOP=0\n' >> "$proj/.pi-box/project.env"
: > "$log"
run_zsh -- echo hi
sleep 0.6
assert_not_grep "$stop_needle" "$log" "project.env 里的 PI_BOX_AUTO_STOP=0 生效（不自动停）"

finish
