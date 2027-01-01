# pi-box 共享函数（宿主 host/* 与容器侧 scripts/* 都 source 它）。
# 只用 bash 3.2 / POSIX 可移植写法（宿主 macOS 自带 bash 也能跑）。

# 输出文件的 sha256（小写十六进制）：自动选 sha256sum（Linux）/ shasum（macOS）
sha256_of() {
  if [ ! -f "${1:?sha256_of: 缺少文件参数}" ]; then
    echo "错误：sha256_of: 文件不存在：$1" >&2
    return 1
  fi
  if command -v sha256sum >/dev/null 2>&1; then
    sha256sum "$1" | awk '{print $1}'
  elif command -v shasum >/dev/null 2>&1; then
    shasum -a 256 "$1" | awk '{print $1}'
  else
    echo "错误：需要 sha256sum 或 shasum 计算校验值。" >&2
    return 1
  fi
}

# 标准输入内容的 sha256（小写十六进制）；工具选择同 sha256_of
sha256_stdin() {
  if command -v sha256sum >/dev/null 2>&1; then
    sha256sum | awk '{print $1}'
  elif command -v shasum >/dev/null 2>&1; then
    shasum -a 256 | awk '{print $1}'
  else
    echo "错误：需要 sha256sum 或 shasum 计算校验值。" >&2
    return 1
  fi
}
