#!/usr/bin/env bash
# host/agent CLI：子命令分发与 init 脚手架（程序强制刷新 / 用户配置保留 / 迁移）
set -uo pipefail
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"

start_suite "host/agent CLI：分发与 init 脚手架"
start_tmp

agent="$repo_dir/host/agent"
proj="$tests_tmp/proj"

# ---- 1) 帮助与未知子命令 ----
out="$(bash "$agent" --help 2>&1)"
assert_eq 0 "$?" "--help 退出码 0"
case "$out" in
  *"用法：agent <子命令>"*) pass "--help 打印用法" ;;
  *) fail "--help 打印用法" "$out" ;;
esac
assert_fail "未知子命令返回非 0" bash "$agent" bogus

# ---- 2) 全新 init ----
bash "$agent" init "$proj" >/dev/null 2>&1
assert_eq 0 "$?" "init 退出码 0"
for f in \
  .agent/README.md .agent/setup \
  .agent/docker/Dockerfile .agent/docker/compose.yaml .agent/docker/project.env \
  .agent/docker/pi-plugins.conf .agent/docker/post-create.sh .agent/docker/ready.sh; do
  assert_file "$proj/$f" "init 生成 $f"
done
assert_exec "$proj/.agent/setup" ".agent/setup 可执行"
assert_exec "$proj/.agent/docker/post-create.sh" "post-create.sh 可执行"
assert_exec "$proj/.agent/docker/ready.sh" "ready.sh 可执行"
assert_no_file "$proj/.vscode" "不再生成 .vscode/"
assert_no_file "$proj/.agent/zsh" "不再生成 .agent/zsh"

assert_grep "PROJECT=proj" "$proj/.agent/docker/project.env" "project.env 含 PROJECT=<目录名>"

# ---- 3) 程序部分强制刷新、用户配置保留 ----
printf '# my docker\n' >> "$proj/.agent/docker/Dockerfile"
printf '# my compose\n' >> "$proj/.agent/docker/compose.yaml"
printf '# corrupted\n' > "$proj/.agent/setup"
bash "$agent" init "$proj" >/dev/null 2>&1
assert_grep "# my docker" "$proj/.agent/docker/Dockerfile" "用户配置 Dockerfile 保留"
assert_grep "# my compose" "$proj/.agent/docker/compose.yaml" "用户配置 compose.yaml 保留"
assert_not_grep "# corrupted" "$proj/.agent/setup" "程序文件 .agent/setup 被强制刷新"


finish
