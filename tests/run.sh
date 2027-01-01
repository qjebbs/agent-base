#!/usr/bin/env bash
# 运行全部测试：tests/run.sh [关键字...]
# 关键字按文件名子串过滤（如 tests/run.sh zsh 只跑 test-zsh-rc.sh）。
# 单个测试退出码：0 通过 / 1 失败 / 77 跳过（缺依赖）。
# 只用 bash + 常见工具（git、jq、zsh 缺了对应断言会自动跳过），可在 macOS/Linux 宿主与容器内跑，不碰真实 HOME/docker。
set -uo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
filters=("$@")

passed=0
failed=0
skipped=0
failed_names=()

for t in "$here"/test-*.sh; do
  name="$(basename "$t")"
  if [ "${#filters[@]}" -gt 0 ]; then
    matched=0
    for f in "${filters[@]}"; do
      case "$name" in
        *"$f"*) matched=1 ;;
      esac
    done
    [ "$matched" -eq 1 ] || continue
  fi
  bash "$t"
  rc=$?
  case "$rc" in
    0) passed=$((passed + 1)) ;;
    77) skipped=$((skipped + 1)) ;;
    *) failed=$((failed + 1)); failed_names+=("$name") ;;
  esac
done

printf '\n==== 汇总：%d 通过，%d 失败，%d 跳过 ====\n' "$passed" "$failed" "$skipped"
if [ "$failed" -gt 0 ]; then
  printf '失败的测试文件：\n'
  for n in "${failed_names[@]}"; do
    printf '  - %s\n' "$n"
  done
  exit 1
fi
