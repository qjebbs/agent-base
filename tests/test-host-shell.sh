#!/usr/bin/env bash
# host/shell：项目根识别（.agent/setup 或 .agent/docker/project.env）与 agent/zsh/pi/herdr 函数装载
set -uo pipefail
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"

start_suite "host/shell：项目识别与函数"
start_tmp

shell_file="$repo_dir/host/shell"
proj="$tests_tmp/proj"
mkdir -p "$proj/.agent/docker" "$proj/a/b/c"
printf 'PROJECT=proj\n' > "$proj/.agent/docker/project.env"

# ---- bash 下识别项目根（只有 project.env，没有 .agent/setup）----
out="$(bash -c "source '$shell_file'; cd '$proj/a/b/c' && _agent_find_project" 2>&1)"
assert_eq "$proj" "$out" "bash：从子目录向上找到项目根（project.env 标记）"

# ---- 只有 .agent/setup 也能识别 ----
proj2="$tests_tmp/proj2"
mkdir -p "$proj2/.agent" "$proj2/sub"
printf '#!/usr/bin/env bash\n' > "$proj2/.agent/setup"
out="$(bash -c "source '$shell_file'; cd '$proj2/sub' && _agent_find_project" 2>&1)"
assert_eq "$proj2" "$out" "bash：.agent/setup 也可作项目标记"

# ---- 不在项目内 → 返回非 0 ----
outside="$tests_tmp/outside"
mkdir -p "$outside"
if bash -c "source '$shell_file'; cd '$outside' && _agent_find_project" >/dev/null 2>&1; then
  fail "项目外识别应失败" "却返回 0"
else
  pass "项目外识别返回非 0"
fi

# ---- zsh 下同样工作 ----
if command -v zsh >/dev/null 2>&1; then
  out="$(zsh -c "source '$shell_file'; cd '$proj/a/b/c' && _agent_find_project" 2>&1)"
  assert_eq "$proj" "$out" "zsh：从子目录向上找到项目根"
  if zsh -c "source '$shell_file'; cd '$outside' && _agent_find_project" >/dev/null 2>&1; then
    fail "zsh：项目外识别应失败" "却返回 0"
  else
    pass "zsh：项目外识别返回非 0"
  fi
else
  printf '  skip zsh 相关断言（未安装 zsh）\n'
fi

# ---- agent 函数把项目目录传给 CLI（用 --help 验证，不碰 docker）----
out="$(bash -c "source '$shell_file'; cd '$proj' && agent --help" 2>&1)"
case "$out" in
  *"用法：agent <子命令>"*) pass "agent 函数在项目内可调用 CLI" ;;
  *) fail "agent 函数在项目内可调用 CLI" "$out" ;;
esac

# ---- 不在项目里调用 agent → 提示 ----
out="$(bash -c "source '$shell_file'; cd '$outside' && agent --help" 2>&1)"
case "$out" in
  *"不在任何含"*) pass "agent 函数在项目外给出提示" ;;
  *) fail "agent 函数在项目外给出提示" "$out" ;;
esac

finish
