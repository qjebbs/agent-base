#!/usr/bin/env bash
# 项目 .agent/setup：agent-base 定位优先级（project.env 的 AGENT_BASE_HOME → ~/.agent-base）、
# 自举 clone（本地 git 仓库模拟远端）、只自举不进容器。
set -uo pipefail
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"

start_suite ".agent/setup：agent-base 定位与自举"
start_tmp

proj="$tests_tmp/proj"
bash "$repo_dir/host/agent" init "$proj" >/dev/null 2>&1
setup="$proj/.agent/setup"

# 干净 HOME（避免命中本机真实的 ~/.agent-base）
home="$tests_tmp/home"
mkdir -p "$home"

run_setup() { # <HOME> [env 赋值...] —— 输出 stdout，返回退出码
  local h="$1"
  shift
  env -u AGENT_BASE_HOME -u AGENT_BASE_URL HOME="$h" "$@" bash "$setup" 2>/dev/null
}

# ---- 1) 全都没有、也没有 URL → 失败并提示 ----
printf 'PROJECT=proj\n' > "$proj/.agent/docker/project.env"
err="$(env -u AGENT_BASE_HOME -u AGENT_BASE_URL HOME="$home" bash "$setup" 2>&1 >/dev/null)"
rc=$?
assert_eq 1 "$rc" "无 agent-base 且无 URL → 退出码 1"
printf '%s\n' "$err" > "$tests_tmp/err.txt"
assert_grep "找不到 agent-base" "$tests_tmp/err.txt" "无 agent-base 时给出提示"

# ---- 2) $HOME/.agent-base 命中 ----
make_fake_base "$home/.agent-base"
out="$(run_setup "$home")"
assert_eq 0 "$?" "有 ~/.agent-base 时退出码 0"
case "$out" in *"安装就绪"*) pass "setup 报安装就绪" ;; *) fail "setup 报安装就绪" "$out" ;; esac
case "$out" in
  *"source \"$home/.agent-base/host/shell\""*) pass "默认路径 ~/.agent-base 命中" ;;
  *) fail "默认路径 ~/.agent-base 命中" "$out" ;;
esac

# ---- 3) project.env 的 AGENT_BASE_HOME 优先于默认路径 ----
alt="$tests_tmp/alt-base"
make_fake_base "$alt"
printf 'PROJECT=proj\nAGENT_BASE_HOME=%s\n' "$alt" > "$proj/.agent/docker/project.env"
out="$(run_setup "$home")"
case "$out" in
  *"source \"$alt/host/shell\""*) pass "project.env 的 AGENT_BASE_HOME 优先" ;;
  *) fail "project.env 的 AGENT_BASE_HOME 优先" "$out" ;;
esac

# ---- 4) 环境变量 AGENT_BASE_HOME 不参与解析 ----
env_home="$tests_tmp/env-base"
make_fake_base "$env_home"
printf 'PROJECT=proj\n' > "$proj/.agent/docker/project.env"
out="$(run_setup "$home" AGENT_BASE_HOME="$env_home")"
case "$out" in
  *"source \"$home/.agent-base/host/shell\""*) pass "环境变量 AGENT_BASE_HOME 被忽略，回退 ~/.agent-base" ;;
  *) fail "环境变量 AGENT_BASE_HOME 被忽略，回退 ~/.agent-base" "$out" ;;
esac

# ---- 5) 自举 clone（AGENT_BASE_URL 指向本地 git 仓库）----
if command -v git >/dev/null 2>&1; then
  home2="$tests_tmp/home2"
  mkdir -p "$home2"
  remote="$tests_tmp/remote-base"
  make_fake_remote_base "$remote"
  printf 'PROJECT=proj\nAGENT_BASE_URL=%s\n' "$remote" > "$proj/.agent/docker/project.env"
  err="$(env -u AGENT_BASE_HOME -u AGENT_BASE_URL HOME="$home2" bash "$setup" 2>&1 >"$tests_tmp/setup.out")"
  rc=$?
  assert_eq 0 "$rc" "自举 clone 退出码 0"
  assert_file "$home2/.agent-base/host/agent" "clone 落到 ~/.agent-base"
  printf '%s\n' "$err" > "$tests_tmp/err.txt"
  assert_grep "正在克隆" "$tests_tmp/err.txt" "clone 时打印提示"
  assert_grep "source \"$home2/.agent-base/host/shell\"" "$tests_tmp/setup.out" "clone 后提示 source 对应的 host/shell"

  # 二次运行：已存在，不再 clone
  err="$(env -u AGENT_BASE_HOME -u AGENT_BASE_URL HOME="$home2" bash "$setup" 2>&1 >/dev/null)"
  printf '%s\n' "$err" > "$tests_tmp/err.txt"
  assert_not_grep "正在克隆" "$tests_tmp/err.txt" "已有 agent-base 时不再 clone"
else
  printf '  skip git clone 相关断言（未安装 git）\n'
fi

# ---- 6) 只自举：不调用 agent CLI、不进容器；提示下一步 ----
fakebase="$tests_tmp/fake-base"
make_fake_base "$fakebase"
cat > "$fakebase/host/agent" <<'SH'
#!/usr/bin/env bash
echo "CLI-EXECUTED $*"
exit 9
SH
chmod +x "$fakebase/host/agent"
printf 'PROJECT=proj\nAGENT_BASE_HOME=%s\n' "$fakebase" > "$proj/.agent/docker/project.env"
out="$(run_setup "$home")"
assert_eq 0 "$?" "setup 退出码 0"
case "$out" in
  *"CLI-EXECUTED"*) fail "setup 不应调用 agent CLI / 进容器" "$out" ;;
  *) pass "setup 不调用 agent CLI（不进容器）" ;;
esac
case "$out" in
  *"agent"*"容器管理"*) pass "setup 列出 agent 命令" ;;
  *) fail "setup 列出 agent 命令" "$out" ;;
esac
case "$out" in
  *"source"*"host/shell"*) pass "setup 提示 source host/shell" ;;
  *) fail "setup 提示 source host/shell" "$out" ;;
esac

finish
