# agent-base 项目关联 zsh 配置（程序文件，由 agent-base 维护，勿手改）：agent init / agent up 会强制覆盖为最新版。
# 由同目录 .zshrc source；项目自有 zsh 配置请写在 .zshrc，本文件只放 agent-base 关联逻辑。
#
# 背景：zsh 在 $ZDOTDIR（本项目 .vscode/shell）里找 .zshrc / .zprofile，
# 因此全局 ~/.zshrc 默认不会被读。这里负责接回全局配置、挂上本项目入口命令与项目补全。
#
# 原始 ZDOTDIR 从哪来：
#   - 项目设置（.vscode/settings.json 的 terminal.integrated.env.* / 容器 entrypoint）→ 必须由本文件接回；
#   - 用户自己设过 ZDOTDIR（~/.zshenv 或 VS Code 用户设置）→ 原来那个目录才是用户真正的配置，
#     VS Code 会把它放在 USER_ZDOTDIR 里；没设过时 USER_ZDOTDIR 就是项目目录或空，回退 $HOME。
#   另外加 _AGENT_USER_RC_SOURCED 标记，保证同一 shell 里 ~/.zshrc 只被接回一次。

# zsh 会把 HISTFILE 默认成 $ZDOTDIR/.zsh_history —— 别让历史记录落到仓库里
[[ $HISTFILE == $ZDOTDIR/* ]] && HISTFILE=$HOME/${HISTFILE:t}

# ---- 接回全局 ~/.zshrc ----
if [[ -z ${_AGENT_USER_RC_SOURCED:-} ]]; then
  _AGENT_USER_RC_SOURCED=1
  _agent_zdotdir=$ZDOTDIR
  _agent_self=${${(%):-%x}:A:h}
  _agent_orig=${USER_ZDOTDIR:-$HOME}
  # USER_ZDOTDIR 若就是本项目目录（说明 ZDOTDIR 是我们设的），回退 $HOME
  [[ ${_agent_orig:A} == $_agent_self ]] && _agent_orig=$HOME
  # 避免递归：目标 .zshrc 若就是本文件所在的 .zshrc，跳过
  if [[ -f $_agent_orig/.zshrc && ! ${_agent_orig:A}/.zshrc -ef ${${(%):-%x}:A} ]]; then
    # 读全局配置时把 ZDOTDIR 临时指回原始目录：compinit 复用它已有的 .zcompdump 缓存
    # （否则会在本目录生成一份新的 dump）。容器里的 ~/.zshrc（init-user-data.sh 生成）只配 history，不跑 compinit。
    ZDOTDIR=$_agent_orig
    source $_agent_orig/.zshrc
  fi
  # macOS 的全局配置一般已跑过 compinit；容器内需要补一次，否则补全脚本里的 compdef 不存在
  if ! (( $+functions[compdef] )); then
    autoload -Uz compinit && compinit -i
  fi
  ZDOTDIR=$_agent_zdotdir
  unset _agent_zdotdir _agent_orig
fi

# 项目自有补全（可选，存在才 source）：<repo>/.agent/completions.zsh
_agent_shell_dir=${${(%):-%x}:A:h}
[[ -f $_agent_shell_dir/../../.agent/completions.zsh ]] && \
  source $_agent_shell_dir/../../.agent/completions.zsh

# 容器入口命令（zsh / pi / herdr）：source .agent/shell（容器内该文件会自行跳过）
source "$_agent_shell_dir/../../.agent/shell"
unset _agent_shell_dir
