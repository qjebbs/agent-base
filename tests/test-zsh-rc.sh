#!/usr/bin/env bash
# .agent/zsh/.zshrc + .agent-base.zshrc：ZDOTDIR 接回全局配置的各种来源与幂等
set -uo pipefail
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"

if ! command -v zsh >/dev/null 2>&1; then
  start_suite ".agent/zsh 接回逻辑"
  skip_suite ".agent/zsh 接回逻辑" "未安装 zsh"
fi

start_suite ".agent/zsh：ZDOTDIR 接回全局配置"
start_tmp

proj="$tests_tmp/proj"
bash "$repo_dir/host/agent" init "$proj" >/dev/null 2>&1
# 隔离：把 .agent/shell 换成 no-op，避免依赖宿主环境
printf '# stub\n' > "$proj/.agent/shell"
zdir="$proj/.agent/zsh"

home="$tests_tmp/home"
home2="$tests_tmp/home2"
home3="$tests_tmp/home3"
userzsh="$tests_tmp/userzsh"
userzsh2="$tests_tmp/userzsh2"
mkdir -p "$home" "$home2" "$home3" "$userzsh" "$userzsh2"

printf 'echo "[home-zshrc]"\n' > "$home/.zshrc"
printf 'echo "[userzsh-zshrc]"\n' > "$userzsh/.zshrc"
printf 'echo "[userzsh2-zshrc]"\n' > "$userzsh2/.zshrc"
printf 'export ZDOTDIR=%s\necho "[home3-zshenv]"\n' "$userzsh" > "$home3/.zshenv"
printf 'echo "[home3-zshrc]"\n' > "$home3/.zshrc"

run_zshrc() { # <HOME> <env 参数...> —— 输出 marker 行 + 最终 ZDOTDIR
  local h="$1"
  shift
  env -u USER_ZDOTDIR -u AGENT_USER_ZDOTDIR -u ZDOTDIR "$@" HOME="$h" ZDOTDIR="$zdir" \
    zsh -c 'compdef() { :; }; source "'"$zdir"'/.zshrc"; echo "ZDOTDIR=$ZDOTDIR"'
}

# ---- A) 项目设 ZDOTDIR，用户无任何配置 → 接回 ~/.zshrc ----
out="$(run_zshrc "$home")"
case "$out" in *"[home-zshrc]"*) pass "无用户配置时接回 ~/.zshrc" ;; *) fail "无用户配置时接回 ~/.zshrc" "$out" ;; esac
case "$out" in *"ZDOTDIR=$zdir"*) pass "接回后 ZDOTDIR 恢复为项目目录" ;; *) fail "接回后 ZDOTDIR 恢复为项目目录" "$out" ;; esac

# ---- B) USER_ZDOTDIR（VS Code 注入）指向用户目录 → 接回那个目录的 .zshrc ----
out="$(run_zshrc "$home2" USER_ZDOTDIR="$userzsh")"
case "$out" in *"[userzsh-zshrc]"*) pass "USER_ZDOTDIR 指向用户目录时接回其 .zshrc" ;; *) fail "USER_ZDOTDIR 指向用户目录时接回其 .zshrc" "$out" ;; esac
case "$out" in *"[home-zshrc]"*) fail "USER_ZDOTDIR 生效时不该读 ~/.zshrc" "$out" ;; *) pass "USER_ZDOTDIR 生效时未误读 ~/.zshrc" ;; esac

# ---- C) AGENT_USER_ZDOTDIR 优先于 USER_ZDOTDIR ----
out="$(run_zshrc "$home2" USER_ZDOTDIR="$userzsh" AGENT_USER_ZDOTDIR="$userzsh2")"
case "$out" in *"[userzsh2-zshrc]"*) pass "AGENT_USER_ZDOTDIR 优先级高于 USER_ZDOTDIR" ;; *) fail "AGENT_USER_ZDOTDIR 优先级高于 USER_ZDOTDIR" "$out" ;; esac

# ---- D) 用户 ~/.zshenv 里设了 ZDOTDIR → 补读 .zshenv 并尊重它 ----
out="$(run_zshrc "$home3")"
case "$out" in *"[home3-zshenv]"*) pass "补读原始 ~/.zshenv" ;; *) fail "补读原始 ~/.zshenv" "$out" ;; esac
case "$out" in *"[userzsh-zshrc]"*) pass "~/.zshenv 里的 ZDOTDIR 被尊重（读该目录 .zshrc）" ;; *) fail "~/.zshenv 里的 ZDOTDIR 被尊重" "$out" ;; esac

# ---- E) 同一 shell 内重复 source → 只接回一次 ----
out="$(env -u USER_ZDOTDIR -u AGENT_USER_ZDOTDIR HOME="$home" ZDOTDIR="$zdir" \
  zsh -c 'compdef() { :; }; source "'"$zdir"'/.zshrc"; source "'"$zdir"'/.zshrc"; echo done' 2>&1)"
n="$(printf '%s\n' "$out" | grep -cF "[home-zshrc]")"
assert_eq 1 "$n" "重复 source 只接回一次"

# ---- F) .zprofile：接回原始 .zprofile（USER_ZDOTDIR 场景）----
printf 'echo "[userzsh-zprofile]"\n' > "$userzsh/.zprofile"
out="$(env -u AGENT_USER_ZDOTDIR HOME="$home2" ZDOTDIR="$zdir" USER_ZDOTDIR="$userzsh" \
  zsh -c 'source "'"$zdir"'/.zprofile"; echo "ZDOTDIR=$ZDOTDIR"')"
case "$out" in *"[userzsh-zprofile]"*) pass ".zprofile 接回 USER_ZDOTDIR 的 .zprofile" ;; *) fail ".zprofile 接回 USER_ZDOTDIR 的 .zprofile" "$out" ;; esac
case "$out" in *"ZDOTDIR=$zdir"*) pass ".zprofile 读完后 ZDOTDIR 恢复" ;; *) fail ".zprofile 读完后 ZDOTDIR 恢复" "$out" ;; esac

# ---- G) .zprofile + .zshrc 同一登录 shell：.zshenv 只补读一次 ----
out="$(env -u USER_ZDOTDIR -u AGENT_USER_ZDOTDIR HOME="$home3" ZDOTDIR="$zdir" \
  zsh -c 'compdef() { :; }; source "'"$zdir"'/.zprofile"; source "'"$zdir"'/.zshrc"; echo done' 2>&1)"
n="$(printf '%s\n' "$out" | grep -cF "[home3-zshenv]")"
assert_eq 1 "$n" "登录 shell 里 .zshenv 只补读一次"

finish
