#!/usr/bin/env bash
# 项目 .pi-box/setup：pi-box 定位优先级（project.env 的 PI_BOX_HOME → ~/.pi-box）、
# 自举 clone（本地 git 仓库模拟远端）、只自举不进容器。
set -uo pipefail
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"

start_suite ".pi-box/setup：pi-box 定位与自举"
start_tmp

proj="$tests_tmp/proj"
bash "$repo_dir/host/pibox" init "$proj" >/dev/null 2>&1
setup="$proj/.pi-box/setup"

# 干净 HOME（避免命中本机真实的 ~/.pi-box）
home="$tests_tmp/home"
mkdir -p "$home"

run_setup() { # <HOME> [env 赋值...] —— 输出 stdout，返回退出码
  local h="$1"
  shift
  env -u PI_BOX_HOME -u PI_BOX_URL HOME="$h" "$@" bash "$setup" 2>/dev/null
}

# ---- 1) 全都没有、也没有 URL → 失败并提示 ----
printf 'PROJECT=proj\n' > "$proj/.pi-box/docker/project.env"
err="$(env -u PI_BOX_HOME -u PI_BOX_URL HOME="$home" bash "$setup" 2>&1 >/dev/null)"
rc=$?
assert_eq 1 "$rc" "无 pi-box 且无 URL → 退出码 1"
printf '%s\n' "$err" > "$tests_tmp/err.txt"
assert_grep "找不到 pi-box" "$tests_tmp/err.txt" "无 pi-box 时给出提示"

# ---- 2) $HOME/.pi-box 命中 ----
make_fake_base "$home/.pi-box"
out="$(run_setup "$home")"
assert_eq 0 "$?" "有 ~/.pi-box 时退出码 0"
case "$out" in *"安装就绪"*) pass "setup 报安装就绪" ;; *) fail "setup 报安装就绪" "$out" ;; esac
case "$out" in
  *"source \"$home/.pi-box/host/shell\""*) pass "默认路径 ~/.pi-box 命中" ;;
  *) fail "默认路径 ~/.pi-box 命中" "$out" ;;
esac

# ---- 3) project.env 的 PI_BOX_HOME 优先于默认路径 ----
alt="$tests_tmp/alt-base"
make_fake_base "$alt"
printf 'PROJECT=proj\nPI_BOX_HOME=%s\n' "$alt" > "$proj/.pi-box/docker/project.env"
out="$(run_setup "$home")"
case "$out" in
  *"source \"$alt/host/shell\""*) pass "project.env 的 PI_BOX_HOME 优先" ;;
  *) fail "project.env 的 PI_BOX_HOME 优先" "$out" ;;
esac

# ---- 4) 环境变量 PI_BOX_HOME 不参与解析 ----
env_home="$tests_tmp/env-base"
make_fake_base "$env_home"
printf 'PROJECT=proj\n' > "$proj/.pi-box/docker/project.env"
out="$(run_setup "$home" PI_BOX_HOME="$env_home")"
case "$out" in
  *"source \"$home/.pi-box/host/shell\""*) pass "环境变量 PI_BOX_HOME 被忽略，回退 ~/.pi-box" ;;
  *) fail "环境变量 PI_BOX_HOME 被忽略，回退 ~/.pi-box" "$out" ;;
esac

# ---- 5) 自举 clone（PI_BOX_URL 指向本地 git 仓库）----
if command -v git >/dev/null 2>&1; then
  home2="$tests_tmp/home2"
  mkdir -p "$home2"
  remote="$tests_tmp/remote-base"
  make_fake_remote_base "$remote"
  printf 'PROJECT=proj\nPI_BOX_URL=%s\n' "$remote" > "$proj/.pi-box/docker/project.env"
  err="$(env -u PI_BOX_HOME -u PI_BOX_URL HOME="$home2" bash "$setup" 2>&1 >"$tests_tmp/setup.out")"
  rc=$?
  assert_eq 0 "$rc" "自举 clone 退出码 0"
  assert_file "$home2/.pi-box/host/pibox" "clone 落到 ~/.pi-box"
  printf '%s\n' "$err" > "$tests_tmp/err.txt"
  assert_grep "正在克隆" "$tests_tmp/err.txt" "clone 时打印提示"
  assert_grep "source \"$home2/.pi-box/host/shell\"" "$tests_tmp/setup.out" "clone 后提示 source 对应的 host/shell"

  # 二次运行：已存在，不再 clone
  err="$(env -u PI_BOX_HOME -u PI_BOX_URL HOME="$home2" bash "$setup" 2>&1 >/dev/null)"
  printf '%s\n' "$err" > "$tests_tmp/err.txt"
  assert_not_grep "正在克隆" "$tests_tmp/err.txt" "已有 pi-box 时不再 clone"
else
  printf '  skip git clone 相关断言（未安装 git）\n'
fi

# ---- 6) 只自举：不调用 pibox CLI、不进容器；提示下一步 ----
fakebase="$tests_tmp/fake-base"
make_fake_base "$fakebase"
cat > "$fakebase/host/pibox" <<'SH'
#!/usr/bin/env bash
echo "CLI-EXECUTED $*"
exit 9
SH
chmod +x "$fakebase/host/pibox"
printf 'PROJECT=proj\nPI_BOX_HOME=%s\n' "$fakebase" > "$proj/.pi-box/docker/project.env"
out="$(run_setup "$home")"
assert_eq 0 "$?" "setup 退出码 0"
case "$out" in
  *"CLI-EXECUTED"*) fail "setup 不应调用 pibox CLI / 进容器" "$out" ;;
  *) pass "setup 不调用 pibox CLI（不进容器）" ;;
esac
case "$out" in
  *"pibox"*"容器管理"*) pass "setup 列出 pibox 命令" ;;
  *) fail "setup 列出 pibox 命令" "$out" ;;
esac
case "$out" in
  *"source"*"host/shell"*) pass "setup 提示 source host/shell" ;;
  *) fail "setup 提示 source host/shell" "$out" ;;
esac

finish
