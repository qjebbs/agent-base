#!/usr/bin/env bash
# host/pibox CLI：子命令分发与 init 脚手架（程序强制刷新 / 用户配置保留 / 迁移）
set -uo pipefail
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"

start_suite "host/pibox CLI：分发与 init 脚手架"
start_tmp

agent="$repo_dir/host/pibox"
proj="$tests_tmp/proj"

# ---- 1) 帮助与未知子命令 ----
out="$(bash "$agent" --help 2>&1)"
assert_eq 0 "$?" "--help 退出码 0"
case "$out" in
  *"用法：pibox <子命令>"*) pass "--help 打印用法" ;;
  *) fail "--help 打印用法" "$out" ;;
esac
assert_fail "未知子命令返回非 0" bash "$agent" bogus

# ---- 2) 全新 init ----
bash "$agent" init "$proj" >/dev/null 2>&1
assert_eq 0 "$?" "init 退出码 0"
for f in \
  .pi-box/README.md .pi-box/setup \
  .pi-box/docker/Dockerfile .pi-box/docker/compose.extra.yml .pi-box/docker/project.env \
  .pi-box/docker/pi-plugins.conf .pi-box/docker/post-create.sh .pi-box/docker/ready.sh; do
  assert_file "$proj/$f" "init 生成 $f"
done
assert_exec "$proj/.pi-box/setup" ".pi-box/setup 可执行"
assert_exec "$proj/.pi-box/docker/post-create.sh" "post-create.sh 可执行"
assert_exec "$proj/.pi-box/docker/ready.sh" "ready.sh 可执行"
assert_no_file "$proj/.vscode" "不再生成 .vscode/"
assert_no_file "$proj/.pi-box/zsh" "不再生成 .pi-box/zsh"

assert_grep "PROJECT=proj" "$proj/.pi-box/docker/project.env" "project.env 含 PROJECT=<目录名>"
assert_no_file "$proj/.pi-box/docker/compose.yaml" "不再生成 compose.yaml（compose 内置在 pi-box）"

# ---- 3) 程序部分强制刷新、用户配置保留 ----
printf '# my docker\n' >> "$proj/.pi-box/docker/Dockerfile"
printf "# my extra\n" >> "$proj/.pi-box/docker/compose.extra.yml"
printf '# corrupted\n' > "$proj/.pi-box/setup"
bash "$agent" init "$proj" >/dev/null 2>&1
assert_grep "# my docker" "$proj/.pi-box/docker/Dockerfile" "用户配置 Dockerfile 保留"
assert_grep "# my extra" "$proj/.pi-box/docker/compose.extra.yml" "用户配置 compose.extra.yml 保留"
assert_not_grep "# corrupted" "$proj/.pi-box/setup" "程序文件 .pi-box/setup 被强制刷新"

# ---- 4) init 不创建 compose.yaml（内置 compose 由 pi-box 提供）----
assert_file "$repo_dir/host/compose/compose.yaml" "内置 host/compose/compose.yaml 存在"

finish
