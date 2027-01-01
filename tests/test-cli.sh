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
  .agent/README.md .agent/bootstrap.sh .agent/up \
  .agent/docker/Dockerfile .agent/docker/compose.yaml .agent/docker/project.env \
  .agent/docker/pi-plugins.conf .agent/docker/post-create.sh .agent/docker/ready.sh; do
  assert_file "$proj/$f" "init 生成 $f"
done
assert_exec "$proj/.agent/up" ".agent/up 可执行"
assert_exec "$proj/.agent/docker/post-create.sh" "post-create.sh 可执行"
assert_exec "$proj/.agent/docker/ready.sh" "ready.sh 可执行"
assert_no_file "$proj/.vscode" "不再生成 .vscode/"
assert_no_file "$proj/.agent/zsh" "不再生成 .agent/zsh"

assert_grep "PROJECT=proj" "$proj/.agent/docker/project.env" "project.env 含 PROJECT=<目录名>"

# ---- 3) 程序部分强制刷新、用户配置保留 ----
printf '# my docker\n' >> "$proj/.agent/docker/Dockerfile"
printf '# my compose\n' >> "$proj/.agent/docker/compose.yaml"
printf '# corrupted\n' > "$proj/.agent/bootstrap.sh"
bash "$agent" init "$proj" >/dev/null 2>&1
assert_grep "# my docker" "$proj/.agent/docker/Dockerfile" "用户配置 Dockerfile 保留"
assert_grep "# my compose" "$proj/.agent/docker/compose.yaml" "用户配置 compose.yaml 保留"
assert_not_grep "# corrupted" "$proj/.agent/bootstrap.sh" "程序文件 .agent/bootstrap.sh 被强制刷新"

# ---- 4) 旧 shell 配置目录迁移：.vscode/shell → .agent/zshrc ----
mkdir -p "$proj/.vscode/shell"
printf '# custom zshrc\n' > "$proj/.vscode/shell/.zshrc"
printf '# old program\n' > "$proj/.vscode/shell/.agent-base.zshrc"
printf 'alias foo=bar\n' > "$proj/.vscode/shell/aliases.zsh"
err="$(bash "$agent" init "$proj" 2>&1 >/dev/null)"
printf '%s\n' "$err" > "$tests_tmp/err.txt"
assert_file "$proj/.agent/zshrc" "旧 .zshrc 迁到 .agent/zshrc"
assert_grep "# custom zshrc" "$proj/.agent/zshrc" "迁移保留 .zshrc 自定义内容"
assert_no_file "$proj/.vscode/shell/.agent-base.zshrc" "旧程序文件被清理"
assert_file "$proj/.vscode/shell/aliases.zsh" "未知用户文件保留原位"
assert_grep "未迁移/冲突" "$tests_tmp/err.txt" "有残留文件时给出告警"

# 冲突：.agent/zshrc 已存在 → 保留旧文件并告警
printf '# old copy\n' > "$proj/.vscode/shell/.zshrc"
err="$(bash "$agent" init "$proj" 2>&1 >/dev/null)"
printf '%s\n' "$err" > "$tests_tmp/err.txt"
assert_grep "# old copy" "$proj/.vscode/shell/.zshrc" "冲突时旧 .zshrc 保留"
assert_not_grep "# old copy" "$proj/.agent/zshrc" "冲突时不覆盖 .agent/zshrc"
assert_grep "已存在" "$tests_tmp/err.txt" "冲突时给出告警"

# ---- 5) 旧 .agent/zsh 目录（上一版布局）迁移 ----
rm -rf "$proj/.vscode/shell" "$proj/.agent/zshrc"
mkdir -p "$proj/.agent/zsh"
printf '# from agent zsh\n' > "$proj/.agent/zsh/.zshrc"
printf '# prog\n' > "$proj/.agent/zsh/.agent-base.zshrc"
printf '# prof\n' > "$proj/.agent/zsh/.zprofile"
err="$(bash "$agent" init "$proj" 2>&1 >/dev/null)"
assert_file "$proj/.agent/zshrc" "旧 .agent/zsh/.zshrc 迁到 .agent/zshrc"
assert_grep "# from agent zsh" "$proj/.agent/zshrc" "迁移保留内容"
assert_no_file "$proj/.agent/zsh" "搬空后旧目录被删除"

# ---- 6) 已废弃的 .agent/down 自动清理 ----
printf '#!/usr/bin/env bash\n' > "$proj/.agent/down"
err="$(bash "$agent" init "$proj" 2>&1 >/dev/null)"
assert_no_file "$proj/.agent/down" "旧 .agent/down 被移除"
printf '%s\n' "$err" > "$tests_tmp/err.txt"
assert_grep ".agent/down" "$tests_tmp/err.txt" "移除 .agent/down 有提示"

finish
