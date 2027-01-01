# 宿主侧公共函数：错误/告警输出兜底 + 共享库（sha256_of 等）。
# 前置条件：调用方已设置 base_dir（pi-box 仓库根）。

PI_BOX_HOME="$base_dir"
. "$base_dir/scripts/lib/common.sh"

die() {
  printf '错误：%s\n' "$*" >&2
  exit 1
}

warn() {
  printf 'WARNING: %s\n' "$*" >&2
}
