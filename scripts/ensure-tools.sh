#!/usr/bin/env bash
# 确保共享工具卷（~/.local）里的 pi / herdr 与 versions.env 的目标版本一致。
# 调用方：容器入口首次启动、宿主 pibox up（检查不匹配时安装）、pibox update-tools。
#
# 用法：
#   ensure-tools.sh --check   只检查：版本一致 exit 0，否则 exit 1（不安装、不打印）
#   ensure-tools.sh           安装/更新；成功静默，失败信息到 stderr
set -euo pipefail

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
base_dir="$(cd "$script_dir/.." && pwd)"
versions_file="$base_dir/versions.env"
. "$script_dir/lib/common.sh"

read_version() {
  local key="$1" default="$2" value
  value="$(awk -F= -v k="$key" '$1 == k { v = substr($0, index($0,"=")+1) } END { print v }' "$versions_file" 2>/dev/null || true)"
  printf '%s' "${value:-$default}"
}
TARGET_PI="${PI_VERSION:-$(read_version PI_VERSION latest)}"
TARGET_HERDR="${HERDR_VERSION:-$(read_version HERDR_VERSION latest)}"
TARGET_PI="${TARGET_PI#v}"
TARGET_HERDR="${TARGET_HERDR#v}"

PI_BIN="${HOME}/.local/bin/pi"
HERDR_BIN="${HOME}/.local/bin/herdr"

pi_version() { "$PI_BIN" --version 2>/dev/null | head -n 1 | tr -d '[:space:]'; }
herdr_version() { "$HERDR_BIN" --version 2>/dev/null | head -n 1 | awk '{print $2}' | tr -d '[:space:]'; }

pi_ok() {
  [ -x "$PI_BIN" ] || return 1
  if [ "$TARGET_PI" = "latest" ]; then return 0; fi
  [ "$(pi_version)" = "$TARGET_PI" ]
}
herdr_ok() {
  [ -x "$HERDR_BIN" ] || return 1
  if [ "$TARGET_HERDR" = "latest" ]; then return 0; fi
  [ "$(herdr_version)" = "$TARGET_HERDR" ]
}

if [ "${1:-}" = "--check" ]; then
  if pi_ok && herdr_ok; then exit 0; else exit 1; fi
fi

export PATH="$HOME/.local/bin:$PATH"
mkdir -p "$HOME/.local/bin"

# 多个容器共享工具卷：用文件锁串行化安装
exec 9>"$HOME/.local/.pi-box-tools.lock"
if command -v flock >/dev/null 2>&1; then
  flock 9 2>/dev/null || true
fi

if ! pi_ok; then
  if ! command -v npm >/dev/null 2>&1; then
    echo "ERROR: PATH 里没有 npm（base 镜像应自带 node/npm）。" >&2
    exit 1
  fi
  npm_out=""
  if ! npm_out="$(npm install --global --prefix "$HOME/.local" --ignore-scripts \
      --no-fund --no-audit --silent \
      "@earendil-works/pi-coding-agent@${TARGET_PI}" 2>&1)"; then
    echo "ERROR: pi 安装失败（目标版本 ${TARGET_PI}）：" >&2
    printf '%s\n' "$npm_out" >&2
    exit 1
  fi
  if ! pi_ok; then
    echo "ERROR: pi 安装后版本仍不匹配（期望 ${TARGET_PI}，实际 $(pi_version)）。" >&2
    exit 1
  fi
fi

install_herdr() {
  local manifest version target url sha tmp actual
  command -v curl >/dev/null 2>&1 || { echo "ERROR: 缺少 curl。" >&2; exit 1; }
  command -v jq >/dev/null 2>&1 || { echo "ERROR: 缺少 jq。" >&2; exit 1; }
  manifest="$(curl -fsSL --retry 3 --connect-timeout 10 --max-time 30 https://herdr.dev/latest.json)" || {
    echo "ERROR: 拉取 herdr release manifest 失败。" >&2
    exit 1
  }
  if [ "$TARGET_HERDR" = "latest" ]; then
    version="$(printf '%s' "$manifest" | jq -r '.version // empty')"
  else
    version="$TARGET_HERDR"
  fi
  if [ -z "$version" ]; then
    echo "ERROR: herdr manifest 里没有版本信息。" >&2
    exit 1
  fi
  case "$(uname -m)" in
    x86_64|amd64) target="linux-x86_64" ;;
    aarch64|arm64) target="linux-aarch64" ;;
    *) echo "ERROR: 不支持的架构 $(uname -m)。" >&2; exit 1 ;;
  esac
  url="$(printf '%s' "$manifest" | jq -r --arg v "$version" --arg t "$target" \
    '.releases[$v].assets[$t] // (if .version == $v then .assets[$t] else empty end) // empty')"
  sha="$(printf '%s' "$manifest" | jq -r --arg v "$version" --arg t "$target" \
    '.releases[$v].sha256[$t] // (if .version == $v then .sha256[$t] else empty end) // empty')"
  if [ -z "$url" ] || [ -z "$sha" ]; then
    echo "ERROR: herdr manifest 里找不到 ${version} 的 ${target} 资产或校验值。" >&2
    exit 1
  fi
  tmp="$(mktemp -d)"
  if ! curl -fsSL --retry 3 --connect-timeout 10 --max-time 120 "$url" -o "$tmp/herdr"; then
    rm -rf "$tmp"
    echo "ERROR: 下载 herdr ${version} 失败。" >&2
    exit 1
  fi
  actual="$(sha256_of "$tmp/herdr")"
  if [ "$actual" != "$sha" ]; then
    rm -rf "$tmp"
    echo "ERROR: herdr ${version} SHA-256 校验失败。" >&2
    exit 1
  fi
  mkdir -p "$HOME/.local/bin"
  mv "$tmp/herdr" "$HERDR_BIN"
  chmod +x "$HERDR_BIN"
  rm -rf "$tmp"
  if [ "$TARGET_HERDR" != "latest" ] && [ "$(herdr_version)" != "$TARGET_HERDR" ]; then
    echo "ERROR: herdr 安装后版本不匹配（期望 ${TARGET_HERDR}，实际 $(herdr_version)）。" >&2
    exit 1
  fi
}

if ! herdr_ok; then
  install_herdr
fi

if ! pi_ok || ! herdr_ok; then
  echo "ERROR: 工具安装后版本校验仍未通过（pi=${TARGET_PI}，herdr=${TARGET_HERDR}）。" >&2
  exit 1
fi
