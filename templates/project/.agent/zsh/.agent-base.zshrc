# agent-base 项目关联 zsh 配置（程序文件，由 agent-base 维护，勿手改）：agent init / agent up 会强制覆盖为最新版。
# 由同目录 .zshrc source；项目自有 zsh 配置请写在 .zshrc，本文件只放 agent-base 关联逻辑。
#
# 背景：zsh 在 $ZDOTDIR（本项目 .agent/zsh）里找 .zshenv / .zshrc / .zprofile，
# 因此全局 ~/.zshenv、~/.zshrc 默认不会被读。这里负责把它们接回一次，再挂上本项目入口命令与项目补全。
#
# 原始 ZDOTDIR（被项目 ZDOTDIR 盖掉之前的那个）怎么找，按优先级：
#   1) AGENT_USER_ZDOTDIR（用户显式指定：可写在项目 .zshrc 的 hook 之前，或宿主环境变量）
#   2) USER_ZDOTDIR（VS Code 注入；用户自己设过 ZDOTDIR 时就是它）
#   3) $HOME
#   指向本项目目录（.agent/zsh）或无值 → 回退 $HOME。
# 先补读原始 .zshenv（项目 ZDOTDIR 让 zsh 跳过了它，用户可能在里面设 ZDOTDIR / PATH）；
# 若它把 ZDOTDIR 改到别的目录（用户自己的 zdotdir），则尊重之，读那个目录的 .zshrc。

# zsh 会把 HISTFILE 默认成 $ZDOTDIR/.zsh_history —— 别让历史记录落到仓库里
[[ $HISTFILE == $ZDOTDIR/* ]] && HISTFILE=$HOME/${HISTFILE:t}

_agent_self=${${(%):-%x}:A:h}
_agent_zdotdir=$ZDOTDIR
_agent_orig=${AGENT_USER_ZDOTDIR:-${USER_ZDOTDIR:-$HOME}}
[[ ${_agent_orig:A} == $_agent_self ]] && _agent_orig=$HOME

# 补读原始 .zshenv（每个 shell 只补一次）
if [[ -z ${_AGENT_USER_ZSHENV_SOURCED:-} && -f $_agent_orig/.zshenv ]]; then
  _AGENT_USER_ZSHENV_SOURCED=1
  ZDOTDIR=$_agent_orig
  source $_agent_orig/.zshenv
fi

# .zshenv 若把 ZDOTDIR 改到了别处（不是本项目目录），那才是用户真正的配置目录
if [[ ${ZDOTDIR:A} != ${_agent_zdotdir:A} ]]; then
  _agent_orig=$ZDOTDIR
fi

# ---- 接回全局 ~/.zshrc（每个 shell 只接一次）----
if [[ -z ${_AGENT_USER_RC_SOURCED:-} ]]; then
  _AGENT_USER_RC_SOURCED=1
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
fi
unset _agent_orig _agent_zdotdir

# 项目自有补全（可选，存在才 source）：<repo>/.agent/completions.zsh
_agent_shell_dir=${${(%):-%x}:A:h}
[[ -f $_agent_shell_dir/../completions.zsh ]] && \
  source $_agent_shell_dir/../completions.zsh

# 容器入口命令（zsh / pi / herdr）：source .agent/shell（容器内该文件会自行跳过）
source "$_agent_shell_dir/../shell"
unset _agent_shell_dir
