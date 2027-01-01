#!/usr/bin/env bash
# 项目 .agent/bootstrap.sh：agent-base 位置解析（project.env 的 AGENT_BASE_HOME / ~/.agent-base / clone）
# 与 .agent/up 的转交行为。
set -uo pipefail
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"

start_suite "bootstrap.sh：agent-base 定位与自举"
start_tmp

lib="$repo_dir/templates/project/.agent/bootstrap.sh"
proj="$tests_tmp/proj"
mkdir -p "$proj/.agent/docker"
cp "$lib" "$proj/.agent/bootstrap.sh"
printf 'PROJECT=proj\nAGENT_BASE_URL=\n' > "$proj/.agent/docker/project.env"

# 干净 HOME（避免命中本机真实的 ~/.agent-base）
home="$tests_tmp/home"
mkdir -p "$home"

resolve_bash() { # <额外 env 赋值...>
  env -u AGENT_BASE_HOME -u AGENT_BASE_URL HOME="$home" "$@" \
    bash -c ". '$proj/.agent/bootstrap.sh'; agent_base_resolve '$proj' \$1 >/dev/null 2>&1; rc=\$?; printf '%s|%s' \"\$rc\" \"\${AGENT_BASE_HOME:-}\"" _ "${RESOLVE_CLONE:-}"
}

# ---- 1) 全都没有 → 失败并提示 ----
out="$(RESOLVE_CLONE="" resolve_bash)"
assert_eq "1|" "$out" "无 agent-base 且无 URL → 失败"

# ---- 2) $HOME/.agent-base 命中 ----
make_fake_base "$home/.agent-base"
out="$(RESOLVE_CLONE="" resolve_bash)"
assert_eq "0|$home/.agent-base" "$out" "默认路径 ~/.agent-base 命中"

# ---- 3) project.env 里的 AGENT_BASE_HOME 优先于默认路径 ----
alt="$tests_tmp/alt-base"
make_fake_base "$alt"
printf 'PROJECT=proj\nAGENT_BASE_HOME=%s\n' "$alt" > "$proj/.agent/docker/project.env"
out="$(RESOLVE_CLONE="" resolve_bash)"
assert_eq "0|$alt" "$out" "project.env 的 AGENT_BASE_HOME 生效"

# ---- 4) 环境变量 AGENT_BASE_HOME 不再参与解析（只认项目特例与默认路径）----
env_home="$tests_tmp/env-base"
make_fake_base "$env_home"
printf 'PROJECT=proj\n' > "$proj/.agent/docker/project.env"
out="$(env -u AGENT_BASE_URL HOME="$home" AGENT_BASE_HOME="$env_home" \
  bash -c ". '$proj/.agent/bootstrap.sh'; agent_base_resolve '$proj' >/dev/null 2>&1; printf '%s|%s' \"\$?\" \"\${AGENT_BASE_HOME:-}\"")"
assert_eq "0|$home/.agent-base" "$out" "环境变量 AGENT_BASE_HOME 被忽略，回退 ~/.agent-base"

# ---- 5) 自举 clone（--clone + AGENT_BASE_URL 指向本地 git 仓库）----
home2="$tests_tmp/home2"
mkdir -p "$home2"
remote="$tests_tmp/remote-base"
if command -v git >/dev/null 2>&1; then
  make_fake_remote_base "$remote"
  printf 'PROJECT=proj\nAGENT_BASE_URL=%s\n' "$remote" > "$proj/.agent/docker/project.env"
  err="$(env -u AGENT_BASE_HOME -u AGENT_BASE_URL HOME="$home2" \
    bash -c ". '$proj/.agent/bootstrap.sh'; agent_base_resolve '$proj' --clone >/dev/null" 2>&1)"
  rc=$?
  assert_eq 0 "$rc" "自举 clone 成功（rc）"
  assert_file "$home2/.agent-base/host/agent" "自举 clone 落到 ~/.agent-base"
  case "$err" in
    *"正在克隆"*) pass "自举时打印克隆提示" ;;
    *) fail "自举时打印克隆提示" "$err" ;;
  esac

  # 二次调用：已存在，不再 clone
  err="$(env -u AGENT_BASE_HOME -u AGENT_BASE_URL HOME="$home2" \
    bash -c ". '$proj/.agent/bootstrap.sh'; agent_base_resolve '$proj' --clone >/dev/null" 2>&1)"
  case "$err" in
    *"正在克隆"*) fail "已有 agent-base 时不再 clone" "$err" ;;
    *) pass "已有 agent-base 时不再 clone" ;;
  esac
else
  printf '  skip git clone 相关断言（未安装 git）\n'
fi

# ---- 6) 不带 --clone 时即使有 URL 也不联网 ----
printf 'PROJECT=proj\nAGENT_BASE_URL=%s\n' "$remote" > "$proj/.agent/docker/project.env"
home3="$tests_tmp/home3"
mkdir -p "$home3"
if env -u AGENT_BASE_HOME -u AGENT_BASE_URL HOME="$home3" \
  bash -c ". '$proj/.agent/bootstrap.sh'; agent_base_resolve '$proj' >/dev/null 2>&1"; then
  fail "不带 --clone 不应成功" "却返回 0"
else
  pass "不带 --clone 时解析失败且不 clone"
fi
assert_no_file "$home3/.agent-base" "不带 --clone 时没有产生 clone"

# ---- 7) zsh 下解析同样可用（bootstrap.sh 会被 bash 与 zsh source）----
if command -v zsh >/dev/null 2>&1; then
  printf 'PROJECT=proj\nAGENT_BASE_HOME=%s\n' "$alt" > "$proj/.agent/docker/project.env"
  out="$(env -u AGENT_BASE_HOME -u AGENT_BASE_URL HOME="$home" \
    zsh -c ". '$proj/.agent/bootstrap.sh'; agent_base_resolve '$proj' >/dev/null 2>&1; printf '%s|%s' \"\$?\" \"\${AGENT_BASE_HOME:-}\"")"
  assert_eq "0|$alt" "$out" "zsh 下解析 AGENT_BASE_HOME 成功"
else
  printf '  skip zsh 断言（未安装 zsh）\n'
fi


# ---- 8) 项目 .agent/up：自举后把命令转交给 agent-base CLI ----
start_tmp
proj2="$tests_tmp/proj2"
bash "$repo_dir/host/agent" init "$proj2" >/dev/null 2>&1
fakebase="$tests_tmp/fake-base"
mkdir -p "$fakebase/host"
cat > "$fakebase/host/agent" <<'SH'
#!/usr/bin/env bash
printf 'cli-args:%s|project:%s|base:%s\n' "$*" "${AGENT_PROJECT_DIR:-}" "${AGENT_BASE_HOME:-}"
SH
chmod +x "$fakebase/host/agent"
out="$(env -u AGENT_BASE_HOME HOME="$home" \
  bash -c "printf 'PROJECT=proj\\nAGENT_BASE_HOME=%s\\n' '$fakebase' >> '$proj2/.agent/docker/project.env'" && \
  env -u AGENT_BASE_HOME HOME="$home" bash "$proj2/.agent/up" --build "echo hi" 2>/dev/null)"
case "$out" in
  *"cli-args:up --build echo hi"*) pass ".agent/up 把参数转交给 agent up" ;;
  *) fail ".agent/up 把参数转交给 agent up" "$out" ;;
esac
case "$out" in
  *"project:$proj2"*) pass ".agent/up 传入 AGENT_PROJECT_DIR" ;;
  *) fail ".agent/up 传入 AGENT_PROJECT_DIR" "$out" ;;
esac
cleanup_tmp
finish
