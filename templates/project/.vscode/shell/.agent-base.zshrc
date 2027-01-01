# agent-base 项目关联 zsh 配置（程序文件，由 agent-base 维护，勿手改）：agent init / agent up 会强制覆盖为最新版。
# 由同目录 .zshrc source；项目自有 zsh 配置请写在 .zshrc，本文件只放 agent-base 关联逻辑。
#
# 背景：zsh 在 $ZDOTDIR（本项目 .vscode/shell）里找 .zshrc / .zprofile，
# 因此全局 ~/.zshrc 默认不会被读。这里负责接回全局配置、挂上本项目入口命令与项目补全。

# zsh 会把 HISTFILE 默认成 $ZDOTDIR/.zsh_history —— 别让历史记录落到仓库里
[[ $HISTFILE == $ZDOTDIR/* ]] && HISTFILE=$HOME/${HISTFILE:t}

# 接回全局 ~/.zshrc：临时把 ZDOTDIR 指回 HOME，复用全局已有的 .zcompdump 缓存
# （否则会在本目录生成一份新 dump）。容器里的 ~/.zshrc（init-user-data.sh 生成）只配 history，不跑 compinit。
_agent_zdotdir=$ZDOTDIR
ZDOTDIR=$HOME
[[ -f $HOME/.zshrc ]] && source $HOME/.zshrc
# macOS 的全局配置一般已跑过 compinit；容器内需要补一次，否则补全脚本里的 compdef 不存在
if ! (( $+functions[compdef] )); then
  autoload -Uz compinit && compinit -i
fi
ZDOTDIR=$_agent_zdotdir
unset _agent_zdotdir

# 项目自有补全（可选，存在才 source）：<repo>/.agent/completions.zsh
_agent_shell_dir=${${(%):-%x}:A:h}
[[ -f $_agent_shell_dir/../../.agent/completions.zsh ]] && \
  source $_agent_shell_dir/../../.agent/completions.zsh

# 容器入口命令（zsh / pi / herdr）：source .agent/shell（容器内该文件会自行跳过）
source "$_agent_shell_dir/../../.agent/shell"
unset _agent_shell_dir
