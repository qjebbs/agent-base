# 登录 shell 的 ZDOTDIR 重定向（见同目录 .zshrc）：接回全局 .zshenv / .zprofile。
# 原始 ZDOTDIR 优先级：AGENT_USER_ZDOTDIR → USER_ZDOTDIR（VS Code 注入）→ $HOME；
# 等于本项目 .agent/zsh 或无值时回退 $HOME。详细说明见 .agent-base.zshrc。
_agent_self=${${(%):-%x}:A:h}
_agent_zdotdir=$ZDOTDIR
_agent_orig=${AGENT_USER_ZDOTDIR:-${USER_ZDOTDIR:-$HOME}}
[[ ${_agent_orig:A} == $_agent_self ]] && _agent_orig=$HOME

# 补读原始 .zshenv（每个 shell 只补一次；.agent-base.zshrc 里若已读过则不重复）
if [[ -z ${_AGENT_USER_ZSHENV_SOURCED:-} && -f $_agent_orig/.zshenv ]]; then
  _AGENT_USER_ZSHENV_SOURCED=1
  ZDOTDIR=$_agent_orig
  source $_agent_orig/.zshenv
fi

# .zshenv 若把 ZDOTDIR 改到了别处（不是本项目目录），那才是用户真正的配置目录
if [[ ${ZDOTDIR:A} != ${_agent_zdotdir:A} ]]; then
  _agent_orig=$ZDOTDIR
fi

if [[ -f $_agent_orig/.zprofile && ! ${_agent_orig:A}/.zprofile -ef ${${(%):-%x}:A} ]]; then
  source $_agent_orig/.zprofile
fi
ZDOTDIR=$_agent_zdotdir
unset _agent_orig _agent_self _agent_zdotdir
