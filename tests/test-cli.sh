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
  .agent/README.md .agent/bootstrap.sh .agent/up .agent/shell \
  .agent/zsh/.agent-base.zshrc .agent/zsh/.zprofile .agent/zsh/.zshrc \
  .agent/docker/Dockerfile .agent/docker/compose.yaml .agent/docker/project.env \
  .agent/docker/pi-plugins.conf .agent/docker/post-create.sh .agent/docker/ready.sh \
  .vscode/settings.json; do
  assert_file "$proj/$f" "init 生成 $f"
done
assert_exec "$proj/.agent/up" ".agent/up 可执行"
assert_exec "$proj/.agent/docker/post-create.sh" "post-create.sh 可执行"
assert_exec "$proj/.agent/docker/ready.sh" "ready.sh 可执行"

assert_grep "PROJECT=proj" "$proj/.agent/docker/project.env" "project.env 含 PROJECT=<目录名>"
assert_grep '"ZDOTDIR": "${workspaceFolder}/.agent/zsh"' "$proj/.vscode/settings.json" "settings.json 指向 .agent/zsh"
assert_grep ".agent-base.zshrc" "$proj/.agent/zsh/.zshrc" ".zshrc 含 hook"

# ---- 3) 程序部分强制刷新、用户配置保留 ----
printf '# my docker\n' >> "$proj/.agent/docker/Dockerfile"
printf '# my compose\n' >> "$proj/.agent/docker/compose.yaml"
printf '# corrupted\n' > "$proj/.agent/shell"
bash "$agent" init "$proj" >/dev/null 2>&1
assert_grep "# my docker" "$proj/.agent/docker/Dockerfile" "用户配置 Dockerfile 保留"
assert_grep "# my compose" "$proj/.agent/docker/compose.yaml" "用户配置 compose.yaml 保留"
assert_not_grep "# corrupted" "$proj/.agent/shell" "程序文件 .agent/shell 被强制刷新"

# ---- 4) .zshrc hook：注释提到不算已接入；接入后幂等 ----
printf '# 以前是 source .agent-base.zshrc，现在删掉了\nalias ll="ls -l"\n' > "$proj/.agent/zsh/.zshrc"
bash "$agent" init "$proj" >/dev/null 2>&1
assert_count 1 "&& source" "$proj/.agent/zsh/.zshrc" "注释提到 .agent-base.zshrc 时仍追加 hook"
assert_grep 'alias ll="ls -l"' "$proj/.agent/zsh/.zshrc" ".zshrc 原有内容保留"
bash "$agent" init "$proj" 2>/dev/null
assert_count 1 "&& source" "$proj/.agent/zsh/.zshrc" "再次 init 不重复追加 hook"

# 已有真实 source 行（自定义写法）→ 不再追加
printf 'source ~/.agent-base/host/shell\n. ./.agent-base.zshrc\n' > "$proj/.agent/zsh/.zshrc"
cp "$proj/.agent/zsh/.zshrc" "$tests_tmp/zshrc.custom"
bash "$agent" init "$proj" >/dev/null 2>&1
if cmp -s "$proj/.agent/zsh/.zshrc" "$tests_tmp/zshrc.custom"; then
  pass "已有真实 source 行时不改动 .zshrc"
else
  fail "已有真实 source 行时不改动 .zshrc" "$(cat "$proj/.agent/zsh/.zshrc")"
fi

# ---- 5) settings.json 自动合并（需要 jq）----
if command -v jq >/dev/null 2>&1; then
  printf '{\n  "editor.tabSize": 2,\n  "terminal.integrated.env.osx": { "FOO": "bar" }\n}\n' > "$proj/.vscode/settings.json"
  bash "$agent" init "$proj" >/dev/null 2>&1
  assert_grep '"editor.tabSize": 2' "$proj/.vscode/settings.json" "合并保留原有设置"
  assert_grep '"FOO": "bar"' "$proj/.vscode/settings.json" "合并保留同名对象里的其它键"
  assert_grep '.agent/zsh' "$proj/.vscode/settings.json" "合并补上 ZDOTDIR"
  cp "$proj/.vscode/settings.json" "$tests_tmp/settings.merged"
  bash "$agent" init "$proj" >/dev/null 2>&1
  if cmp -s "$proj/.vscode/settings.json" "$tests_tmp/settings.merged"; then
    pass "settings.json 合并幂等"
  else
    fail "settings.json 合并幂等" "第二次 init 改动了 settings.json"
  fi
fi

# ---- 6) 旧 .vscode/shell 迁移 ----
rm -rf "$proj/.agent/zsh"
mkdir -p "$proj/.vscode/shell"
printf '# custom zshrc\n' > "$proj/.vscode/shell/.zshrc"
printf 'alias foo=bar\n' > "$proj/.vscode/shell/aliases.zsh"
bash "$agent" init "$proj" >/dev/null 2>&1
assert_file "$proj/.agent/zsh/.zshrc" "迁移后 .zshrc 到位"
assert_grep "# custom zshrc" "$proj/.agent/zsh/.zshrc" "迁移保留 .zshrc 自定义内容"
assert_file "$proj/.agent/zsh/aliases.zsh" "迁移保留用户自建文件"
assert_no_file "$proj/.vscode/shell" "搬空后旧目录被删除"

# 冲突：目标已存在 → 旧文件保留、告警、不覆盖
mkdir -p "$proj/.vscode/shell"
printf '# old copy\n' > "$proj/.vscode/shell/.zshrc"
err="$(bash "$agent" init "$proj" 2>&1 >/dev/null)"
assert_grep "# old copy" "$proj/.vscode/shell/.zshrc" "冲突时旧文件保留"
printf '%s\n' "$err" > "$tests_tmp/err.txt"
assert_grep "已存在" "$tests_tmp/err.txt" "冲突时给出告警"
assert_not_grep "# old copy" "$proj/.agent/zsh/.zshrc" "冲突时不覆盖新文件"

# ---- 7) 已废弃的 .agent/down 自动清理 ----
printf '#!/usr/bin/env bash\n' > "$proj/.agent/down"
err="$(bash "$agent" init "$proj" 2>&1 >/dev/null)"
assert_no_file "$proj/.agent/down" "旧 .agent/down 被移除"
printf '%s\n' "$err" > "$tests_tmp/err.txt"
assert_grep ".agent/down" "$tests_tmp/err.txt" "移除 .agent/down 有提示"

finish
