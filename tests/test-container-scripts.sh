#!/usr/bin/env bash
# 容器侧脚本：scripts/lib/common.sh（sha256_of）、ensure-tools --check、
# sync-pi-plugins（清单合并/增删语义）、init-user-data（符号链接与 --force 迁移）
set -uo pipefail
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"

# ============ 1) scripts/lib/common.sh: sha256_of ============
start_suite "scripts/lib/common.sh：sha256_of"
start_tmp
printf 'abc' > "$tests_tmp/abc"
got="$(bash -c ". '$repo_dir/scripts/lib/common.sh'; sha256_of '$tests_tmp/abc'")"
assert_eq "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad" "$got" "sha256_of('abc') 值正确"
if bash -c ". '$repo_dir/scripts/lib/common.sh'; sha256_of '$tests_tmp/nope'" >/dev/null 2>&1; then
  fail "sha256_of 缺文件应失败" "却返回 0"
else
  pass "sha256_of 缺文件返回非 0"
fi
cleanup_tmp

# ============ 2) ensure-tools.sh --check ============
start_suite "ensure-tools.sh：版本检查"
start_tmp
make_versions() { # <home> <pi版本> <herdr版本>
  mkdir -p "$1/.local/bin"
  printf '#!/usr/bin/env bash\necho "%s"\n' "$2" > "$1/.local/bin/pi"
  printf '#!/usr/bin/env bash\necho "herdr %s"\n' "$3" > "$1/.local/bin/herdr"
  chmod +x "$1/.local/bin/pi" "$1/.local/bin/herdr"
}
h="$tests_tmp/home-ok"
make_versions "$h" "1.12.0" "0.9.5"
env HOME="$h" PI_VERSION=1.12.0 HERDR_VERSION=0.9.5 \
  bash "$repo_dir/scripts/ensure-tools.sh" --check
assert_eq 0 "$?" "版本一致时 --check 返回 0"

h2="$tests_tmp/home-bad-pi"
make_versions "$h2" "1.11.0" "0.9.5"
if env HOME="$h2" PI_VERSION=1.12.0 HERDR_VERSION=0.9.5 \
  bash "$repo_dir/scripts/ensure-tools.sh" --check >/dev/null 2>&1; then
  fail "pi 版本不符时 --check 应失败" "却返回 0"
else
  pass "pi 版本不符时 --check 返回非 0"
fi

h3="$tests_tmp/home-bad-herdr"
make_versions "$h3" "1.12.0" "0.9.4"
if env HOME="$h3" PI_VERSION=1.12.0 HERDR_VERSION=0.9.5 \
  bash "$repo_dir/scripts/ensure-tools.sh" --check >/dev/null 2>&1; then
  fail "herdr 版本不符时 --check 应失败" "却返回 0"
else
  pass "herdr 版本不符时 --check 返回非 0"
fi

h4="$tests_tmp/home-latest"
make_versions "$h4" "1.12.0" "0.9.5"
env HOME="$h4" PI_VERSION=1.12.0 HERDR_VERSION=latest \
  bash "$repo_dir/scripts/ensure-tools.sh" --check
assert_eq 0 "$?" "HERDR_VERSION=latest 时不校验版本"

h5="$tests_tmp/home-empty"
mkdir -p "$h5"
if env HOME="$h5" PI_VERSION=1.12.0 HERDR_VERSION=0.9.5 \
  bash "$repo_dir/scripts/ensure-tools.sh" --check >/dev/null 2>&1; then
  fail "工具缺失时 --check 应失败" "却返回 0"
else
  pass "工具缺失时 --check 返回非 0"
fi
cleanup_tmp

# ============ 3) sync-pi-plugins.sh ============
if ! command -v jq >/dev/null 2>&1; then
  printf '\n-- sync-pi-plugins.sh（跳过：未安装 jq）--\n'
else
  start_suite "sync-pi-plugins.sh：清单合并与增删"
  start_tmp
  # 不依赖仓库实际配置：用临时 HOME 下的全局清单 + 项目清单做固定夹具
  sync_dir="$tests_tmp/sync"
  mkdir -p "$sync_dir/scripts"
  cp "$repo_dir/scripts/sync-pi-plugins.sh" "$sync_dir/scripts/sync-pi-plugins.sh"
  home_sync="$tests_tmp/home-sync"
  mkdir -p "$home_sync/.pi-box-shared"
  {
    printf '# 全局夹具\n'
    printf 'npm:base-a\n'
    printf 'npm:base-b\n'
  } > "$home_sync/.pi-box-shared/pi-plugins.conf"
  proj="$tests_tmp/plugin-proj"
  mkdir -p "$proj/.pi-box/docker"
  {
    printf '# 项目自选插件\n'
    printf 'npm:proj-x   # 行尾注释\n'
    printf 'npm:proj-y\n'
    printf 'npm:base-a\n'
  } > "$proj/.pi-box/pi-plugins.conf"
  agentdir="$tests_tmp/pi-agent"
  mkdir -p "$agentdir" "$tests_tmp/pbin"
  printf '{"packages":["npm:base-a","npm:old-plugin"]}\n' > "$agentdir/settings.json"
  cat > "$tests_tmp/pbin/pi" <<'EOF'
#!/usr/bin/env bash
printf 'pi %s\n' "$*" >> "${FAKE_PI_LOG:?}"
exit 0
EOF
  chmod +x "$tests_tmp/pbin/pi"
  log="$tests_tmp/pi.log"
  : > "$log"
  env PATH="$tests_tmp/pbin:$PATH" FAKE_PI_LOG="$log" HOME="$home_sync" \
    PI_BOX_REPO="$proj" PI_CODING_AGENT_DIR="$agentdir" \
    bash "$sync_dir/scripts/sync-pi-plugins.sh" >/dev/null 2>&1
  assert_eq 0 "$?" "sync-pi-plugins 退出码 0"
  assert_grep "pi install npm:base-b" "$log" "安装全局清单缺失项（base-b）"
  assert_grep "pi install npm:proj-x" "$log" "安装项目清单项（忽略行尾注释）"
  assert_grep "pi install npm:proj-y" "$log" "安装项目清单项（proj-y）"
  assert_grep "pi remove npm:old-plugin" "$log" "移除清单外已装插件"
  assert_not_grep "pi install npm:base-a" "$log" "已装且在清单内的不重复安装"
  assert_not_grep "pi remove npm:base-a" "$log" "全局清单项不被误删（项目清单重复项去重）"
  # 只有项目清单（无全局清单文件）也能工作
  rm -f "$home_sync/.pi-box-shared/pi-plugins.conf"
  : > "$log"
  env PATH="$tests_tmp/pbin:$PATH" FAKE_PI_LOG="$log" HOME="$home_sync" \
    PI_BOX_REPO="$proj" PI_CODING_AGENT_DIR="$agentdir" \
    bash "$sync_dir/scripts/sync-pi-plugins.sh" >/dev/null 2>&1
  assert_eq 0 "$?" "缺全局清单时 sync-pi-plugins 退出码 0"
  cleanup_tmp
fi

# ============ 4) init-user-data.sh ============
start_suite "init-user-data.sh：符号链接与迁移"
start_tmp
make_iud_home() { # <home>
  mkdir -p "$1/.pi-box-data/pi-agent" "$1/.pi-box-shared"
  printf '{}\n' > "$1/.pi-box-shared/auth.json"
}
run_iud() { # <home> [--force]
  local h="$1"
  shift
  env HOME="$h" PI_BOX_REPO="$tests_tmp/repo" bash "$repo_dir/scripts/init-user-data.sh" ${1+"$@"}
}
# 运行并校验退出码：不符时把脚本 stderr 打印出来（否则会被重定向吞掉，难定位平台差异）
run_iud_check() { # <期望退出码> <名称> <home> [参数...]
  local want="$1" name="$2" home="$3" errf rc
  shift 3
  errf="$tests_tmp/iud-err.$$"
  run_iud "$home" "$@" >/dev/null 2>"$errf"
  rc=$?
  if [ "$rc" = "$want" ]; then
    pass "$name"
  else
    fail "$name" "期望 [$want]，实际 [$rc]"
    [ -s "$errf" ] && sed 's/^/       init-user-data: /' "$errf"
  fi
  rm -f "$errf"
}

h="$tests_tmp/h1"
make_iud_home "$h"
# 旧版遗留的 vision.json 共享软链应被清理
ln -s "$h/.pi-box-shared/vision.json" "$h/.pi-box-data/pi-agent/vision.json"
run_iud_check 0 "首次运行退出码 0" "$h"
assert_no_file "$h/.pi-box-data/pi-agent/vision.json" "清理旧版 vision.json 遗留软链"
assert_file "$h/.pi-box-data/pi-agent/trust.json" "初始化写入 trust.json"
assert_grep "$tests_tmp/repo" "$h/.pi-box-data/pi-agent/trust.json" "trust.json 信任容器内工作区"
[ -L "$h/.pi/agent" ] && pass ".pi/agent 是指向卷的符号链接" || fail ".pi/agent 是指向卷的符号链接" "$(ls -ld "$h/.pi" 2>&1)"
assert_eq "$h/.pi-box-data/pi-agent" "$(readlink "$h/.pi/agent" 2>/dev/null)" "符号链接目标为卷内 pi-agent"
assert_eq "$h/.pi-box-data/zsh-history/zsh_history" "$(readlink "$h/.zsh_history" 2>/dev/null)" ".zsh_history 链接到卷"
assert_eq "$h/.pi-box-data/ssh" "$(readlink "$h/.ssh" 2>/dev/null)" ".ssh 链接到卷"
perm="$(ls -ld "$h/.pi-box-data/ssh" 2>/dev/null | awk '{print $1}')"
assert_eq "drwx------" "$perm" "卷侧 ssh 目录权限 700"
assert_grep "zsh-history.zsh" "$h/.zshrc" "容器 ~/.zshrc 接入 zsh-history.zsh"
assert_grep "zsh-interactive.zsh" "$h/.zshrc" "容器 ~/.zshrc 接入 zsh-interactive.zsh"
assert_grep "PI_BOX_REPO/.pi-box/zshrc" "$h/.zshrc" "容器 ~/.zshrc 接入项目 .pi-box/zshrc"
assert_grep "PI_BOX_REPO/.pi-box/completions.zsh" "$h/.zshrc" "容器 ~/.zshrc 接入项目补全"

run_iud "$h" >/dev/null 2>&1
assert_eq 0 "$?" "重复运行退出码 0（幂等）"

# 非空真实目录 → 拒绝覆盖且返回 1
rm "$h/.pi/agent"
mkdir -p "$h/.pi/agent"
printf 'x\n' > "$h/.pi/agent/junk"
err="$(run_iud "$h" 2>&1 >/dev/null)"
assert_eq 1 "$?" "非空真实目录时退出码 1"
printf '%s\n' "$err" > "$tests_tmp/err.txt"
assert_grep "不覆盖" "$tests_tmp/err.txt" "非空真实目录给出告警"

# --force 且卷侧为空 → 内容迁入卷并建立链接
h2="$tests_tmp/h2"
make_iud_home "$h2"
mkdir -p "$h2/.pi/agent"
printf 'mine\n' > "$h2/.pi/agent/data.txt"
run_iud "$h2" --force >/dev/null 2>&1
assert_eq 0 "$?" "--force 迁移退出码 0"
assert_file "$h2/.pi-box-data/pi-agent/data.txt" "--force 把真实目录内容迁入卷"
[ -L "$h2/.pi/agent" ] && pass "--force 后 .pi/agent 变为符号链接" || fail "--force 后 .pi/agent 变为符号链接" "$(ls -ld "$h2/.pi/agent" 2>&1)"

# 已存在的非托管 ~/.zshrc 不被覆盖
h3="$tests_tmp/h3"
make_iud_home "$h3"
printf '# my own zshrc\nalias keep=1\n' > "$h3/.zshrc"
err="$(run_iud "$h3" 2>&1 >/dev/null)"
printf '%s\n' "$err" > "$tests_tmp/err.txt"
assert_grep "# my own zshrc" "$h3/.zshrc" "非托管 ~/.zshrc 不被覆盖"
assert_grep "不受本脚本托管" "$tests_tmp/err.txt" "非托管 ~/.zshrc 给出告警"
cleanup_tmp


start_tmp
# 容器 ~/.zshrc 会 source 项目级 .pi-box/zshrc 与 .pi-box/completions.zsh（用 zsh 实测）
if command -v zsh >/dev/null 2>&1; then
  h4="$tests_tmp/h4"
  make_iud_home "$h4"
  repo4="$tests_tmp/repo4"
  mkdir -p "$repo4/.pi-box"
  printf 'echo "[proj-zshrc]"\n' > "$repo4/.pi-box/zshrc"
  printf 'echo "[proj-completions]"\n' > "$repo4/.pi-box/completions.zsh"
  printf 'export SHARED_ENV_TEST=shared-ok\n' > "$h4/.pi-box-shared/env"
  env HOME="$h4" PI_BOX_REPO="$repo4" bash "$repo_dir/scripts/init-user-data.sh" >/dev/null 2>&1
  out="$(env HOME="$h4" PI_BOX_REPO="$repo4" zsh -c 'source "$HOME/.zshrc"' 2>&1)"
  out="$out$(env HOME="$h4" PI_BOX_REPO="$repo4" zsh -c 'source "$HOME/.zshrc"; echo "[shared-env:$SHARED_ENV_TEST]"' 2>&1)"
  case "$out" in
    *"[proj-zshrc]"*) pass "zsh 读容器 ~/.zshrc 时 source 项目 .pi-box/zshrc" ;;
    *) fail "zsh 读容器 ~/.zshrc 时 source 项目 .pi-box/zshrc" "$out" ;;
  esac
  case "$out" in
    *"[proj-completions]"*) pass "zsh 读容器 ~/.zshrc 时 source 项目 .pi-box/completions.zsh" ;;
    *) fail "zsh 读容器 ~/.zshrc 时 source 项目 .pi-box/completions.zsh" "$out" ;;
  esac
  case "$out" in
    *"[shared-env:shared-ok]"*) pass "zsh 读容器 ~/.zshrc 时 source 全局 ~/.pi-box-shared/env" ;;
    *) fail "zsh 读容器 ~/.zshrc 时 source 全局 ~/.pi-box-shared/env" "$out" ;;
  esac
  # 没有项目配置时也不报错
  repo5="$tests_tmp/repo5"
  mkdir -p "$repo5"
  if env HOME="$h4" PI_BOX_REPO="$repo5" zsh -c 'source "$HOME/.zshrc"' >/dev/null 2>&1; then
    pass "项目无 .pi-box/zshrc 时 ~/.zshrc 正常加载"
  else
    fail "项目无 .pi-box/zshrc 时 ~/.zshrc 正常加载" "返回非 0"
  fi
else
  printf '  skip zsh source 断言（未安装 zsh）\n'
fi
finish
