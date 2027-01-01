# agent-base 位置解析与自举（被 .agent/up / .agent/down / .agent/shell source）。
# 程序文件（agent-base 维护，勿手改）：agent init / agent up 会强制覆盖为最新版。
# 兼容 bash 与 zsh：被 .agent/up|down（bash）与 .agent/shell（zsh）source。
#
# 解析顺序（第一个存在 host/agent 的胜出）：
#   1) $AGENT_BASE_HOME 环境变量
#   2) 项目 .agent/docker/project.env 里的 AGENT_BASE_HOME
#   3) $HOME/.agent-base
#   4) allow_clone 时：按 AGENT_BASE_URL（环境变量或 project.env）git clone 到 clone 目标
# clone 目标：$AGENT_BASE_HOME → project.env 的 AGENT_BASE_HOME → $HOME/.agent-base

agent_base_ok() { [ -f "$1/host/agent" ]; }

# 从 project.env 取一个 KEY=VALUE 的值（去掉引号与首尾空白）；没有则输出空
agent_base_env_val() {
  local f="$1/.agent/docker/project.env"
  [ -f "$f" ] || return 0
  grep -E "^[[:space:]]*$2=" "$f" 2>/dev/null | tail -n 1 | cut -d= -f2- \
    | tr -d "\"'" | sed 's/^[[:space:]]*//; s/[[:space:]]*$//' || true
}

agent_base_url() {
  local root="$1" url
  url="${AGENT_BASE_URL:-$(agent_base_env_val "$root" AGENT_BASE_URL)}"
  printf '%s' "$url"
}

# 用法：agent_base_resolve <项目根> [--clone]
# 成功后导出 AGENT_BASE_HOME；失败返回 1 并在 stderr 说明怎么办。
agent_base_resolve() {
  local root="${1:?agent_base_resolve: 缺少项目根}" allow_clone=0
  [ "${2:-}" = "--clone" ] && allow_clone=1

  local candidate
  for candidate in \
    "${AGENT_BASE_HOME:-}" \
    "$(agent_base_env_val "$root" AGENT_BASE_HOME)" \
    "$HOME/.agent-base"; do
    [ -n "$candidate" ] || continue
    if agent_base_ok "$candidate"; then
      export AGENT_BASE_HOME="$candidate"
      return 0
    fi
  done

  local dest url
  dest="${AGENT_BASE_HOME:-$(agent_base_env_val "$root" AGENT_BASE_HOME)}"
  dest="${dest:-$HOME/.agent-base}"
  url="$(agent_base_url "$root")"

  if [ "$allow_clone" -eq 1 ] && [ -n "$url" ]; then
    if ! command -v git >/dev/null 2>&1; then
      echo "错误：需要 git 才能自举 agent-base（$url）。" >&2
      return 1
    fi
    echo "agent: 未找到 agent-base，正在克隆 $url → $dest …" >&2
    mkdir -p "$(dirname "$dest")"
    if git clone "$url" "$dest" >/dev/null 2>&1 && agent_base_ok "$dest"; then
      echo "agent: agent-base 就绪（$dest）。" >&2
      export AGENT_BASE_HOME="$dest"
      return 0
    fi
    echo "错误：克隆 agent-base 失败（$url → $dest）；检查仓库地址与网络。" >&2
    return 1
  fi

  if [ -n "$url" ]; then
    echo "错误：找不到 agent-base（$dest）。跑 .agent/up 会自动克隆 $url。" >&2
  else
    echo "错误：找不到 agent-base。请在 .agent/docker/project.env 里写 AGENT_BASE_URL（跑 .agent/up 会自动克隆），" >&2
    echo "      或手动 clone 一份并设置 AGENT_BASE_HOME。" >&2
  fi
  return 1
}
