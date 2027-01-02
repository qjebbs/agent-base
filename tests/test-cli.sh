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

home="$tests_tmp/home"
mkdir -p "$home"

# ---- 2) 全新 init ----
env HOME="$home" bash "$agent" init "$proj" >/dev/null 2>&1
assert_eq 0 "$?" "init 退出码 0"
for f in \
  .pi-box/README.md .pi-box/setup \
  .pi-box/Dockerfile .pi-box/compose.extra.yml .pi-box/project.env \
  .pi-box/pi-plugins.conf .pi-box/post-create.sh .pi-box/ready.sh; do
  assert_file "$proj/$f" "init 生成 $f"
done
assert_exec "$proj/.pi-box/setup" ".pi-box/setup 可执行"
assert_exec "$proj/.pi-box/post-create.sh" "post-create.sh 可执行"
assert_exec "$proj/.pi-box/ready.sh" "ready.sh 可执行"
assert_no_file "$proj/.vscode" "不再生成 .vscode/"
assert_no_file "$proj/.pi-box/zsh" "不再生成 .pi-box/zsh"

assert_grep "PROJECT=proj" "$proj/.pi-box/project.env" "project.env 含 PROJECT=<目录名>"
assert_no_file "$proj/.pi-box/compose.yaml" "不再生成 compose.yaml（compose 内置在 pi-box）"
# 全局共享目录模板：init 时自动生成待编辑文件（不覆盖已存在）
assert_file "$home/.pi-box-shared/env" "init 生成全局 ~/.pi-box-shared/env"
assert_file "$home/.pi-box-shared/pi-plugins.conf" "init 生成全局 ~/.pi-box-shared/pi-plugins.conf"
assert_not_grep "npm:pi-web-access$" "$proj/.pi-box/pi-plugins.conf" "项目插件模板不预置任何生效插件"
printf 'npm:my-global-plugin\n' >> "$home/.pi-box-shared/pi-plugins.conf"
printf 'FOO=bar\n' >> "$home/.pi-box-shared/env"
env HOME="$home" bash "$agent" init "$proj" >/dev/null 2>&1
assert_grep "npm:my-global-plugin" "$home/.pi-box-shared/pi-plugins.conf" "重复 init 保留已编辑的全局插件清单"
assert_grep "FOO=bar" "$home/.pi-box-shared/env" "重复 init 保留已编辑的全局 env"

# ---- 2c) 旧全局 env：init 把模板新增可选项（注释）补进去并提示，不覆盖已有值 ----
global_env="$home/.pi-box-shared/env"
grep -Ev '^(# )?(PI_VERSION|HERDR_VERSION)=|新增可选项' "$global_env" > "$tests_tmp/genv.old" || true
mv "$tests_tmp/genv.old" "$global_env"
err="$(env HOME="$home" bash "$agent" init "$proj" 2>&1 >/dev/null)"
printf '%s\n' "$err" > "$tests_tmp/genv-notice.txt"
assert_grep "已追加新增可选项注释" "$tests_tmp/genv-notice.txt" "旧全局 env 收到新增可选项提示"
assert_grep "# PI_VERSION=" "$global_env" "全局 env 模板新增可选项以注释追加"
assert_grep "# HERDR_VERSION=" "$global_env" "全局 env 新增的 HERDR_VERSION 以注释追加"
assert_grep "FOO=bar" "$global_env" "全局 env 既有配置保留"
env HOME="$home" bash "$agent" init "$proj" >/dev/null 2>&1
assert_count 1 "PI_VERSION=" "$global_env" "重复 init 不重复追加全局可选项"

# ---- 2b) project.env 模板必须列出所有可配置变量（从代码自动推导，不手工维护清单）----
# 可配置变量来源：
#   1) host/lib/config.sh 里以 ${VAR:-默认值} 形式自引用的变量
#   2) .pi-box/setup 用 pibox_env_val 从 project.env 读取的变量
env_tpl="$repo_dir/templates/project/.pi-box/project.env"
env_vars="$(
  {
    sed -nE 's/^[[:space:]]*(export[[:space:]]+)?([A-Za-z_][A-Za-z0-9_]*)="\$\{\2:-.*/\2/p' "$repo_dir/host/lib/config.sh"
    grep -oE 'pibox_env_val "[^"]*" [A-Za-z_][A-Za-z0-9_]*' "$repo_dir/templates/project/.pi-box/setup" \
      | awk '{print $NF}'
  } | sort -u
)"
if [ -z "$env_vars" ]; then
  fail "project.env 模板覆盖所有可配置变量" "未能从代码推导出可配置变量清单"
else
  missing=""
  for var in $env_vars; do
    if ! grep -Eq "^[[:space:]]*(#[[:space:]]*)?${var}=" "$env_tpl"; then
      missing="$missing $var"
    fi
  done
  if [ -z "$missing" ]; then
    pass "project.env 模板列出所有可配置变量（$(printf '%s' "$env_vars" | tr '\n' ' ' | sed 's/ *$//')）"
  else
    fail "project.env 模板列出所有可配置变量" "模板缺少:$missing"
  fi
fi

# ---- 3) 程序部分强制刷新、用户配置保留 ----
printf '# my docker\n' >> "$proj/.pi-box/Dockerfile"
printf "# my extra\n" >> "$proj/.pi-box/compose.extra.yml"
printf '# corrupted\n' > "$proj/.pi-box/setup"
env HOME="$home" bash "$agent" init "$proj" >/dev/null 2>&1
assert_grep "# my docker" "$proj/.pi-box/Dockerfile" "用户配置 Dockerfile 保留"
assert_grep "# my extra" "$proj/.pi-box/compose.extra.yml" "用户配置 compose.extra.yml 保留"
assert_not_grep "# corrupted" "$proj/.pi-box/setup" "程序文件 .pi-box/setup 被强制刷新"

# ---- 4) init 不创建 compose.yaml（内置 compose 由 pi-box 提供）----
assert_file "$repo_dir/host/compose/compose.yaml" "内置 host/compose/compose.yaml 存在"

# ---- 5) 旧 project.env：init/up/zsh 会把模板新增可选项（注释）补进已有文件并提示 ----
# 模拟旧版本生成的文件（没有新增的自动停机/轮询可选注释，但已有一个用户自学值）
env_dst="$proj/.pi-box/project.env"
grep -Ev 'PI_BOX_(AUTO_STOP|IDLE_STOP|LEASE_POLL|PI_POLL|RUN_DIR)=|新增可选项' "$env_dst" > "$tests_tmp/env.old" || true
printf 'PI_BOX_PI_POLL=5\n' >> "$tests_tmp/env.old"
mv "$tests_tmp/env.old" "$env_dst"
err="$(env HOME="$home" bash "$agent" init "$proj" 2>&1 >/dev/null)"
printf '%s\n' "$err" > "$tests_tmp/env-notice.txt"
assert_grep "已追加新增可选项注释" "$tests_tmp/env-notice.txt" "旧 project.env 收到新增可选项提示"
assert_grep "# PI_BOX_AUTO_STOP=0" "$env_dst" "模板新增可选项以注释追加到旧 project.env"
assert_grep "PI_BOX_PI_POLL=5" "$env_dst" "用户已有配置值保留"
assert_count 1 "PI_BOX_PI_POLL" "$env_dst" "用户已配置的 key 不重复追加注释"
env HOME="$home" bash "$agent" init "$proj" >/dev/null 2>&1
assert_count 1 "PI_BOX_AUTO_STOP" "$env_dst" "重复 init 不重复追加"

# ---- 5b) 旧 project.env 结尾无换行：追加注释不能粘在最后一行后面 ----
# 再次模拟旧文件，且故意去掉结尾换行
grep -Ev 'PI_BOX_(AUTO_STOP|IDLE_STOP|LEASE_POLL|PI_POLL|RUN_DIR)=|新增可选项' "$env_dst" > "$tests_tmp/env.old" || true
printf '%s' 'PI_BOX_PI_POLL=5' >> "$tests_tmp/env.old"
[ -n "$(tail -c 1 "$tests_tmp/env.old")" ]
mv "$tests_tmp/env.old" "$env_dst"
env HOME="$home" bash "$agent" init "$proj" >/dev/null 2>&1
if grep -qxF 'PI_BOX_PI_POLL=5' "$env_dst"; then
  pass "无结尾换行时最后一行保持独立"
else
  fail "无结尾换行时最后一行保持独立" "$(grep -n 'PI_BOX_PI_POLL' "$env_dst" 2>/dev/null)"
fi
if grep -q '^# ---- pi-box 新增可选项' "$env_dst"; then
  pass "无结尾换行时标题行独立成行"
else
  fail "无结尾换行时标题行独立成行" "$(tail -n 3 "$env_dst" 2>/dev/null)"
fi
assert_not_grep "5# CONTAINER" "$env_dst" "追加注释未粘贴到最后一行"
assert_count 1 "PI_BOX_AUTO_STOP" "$env_dst" "无结尾换行时也只追加一次"

finish
