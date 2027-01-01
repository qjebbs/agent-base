# 登录 shell 的 ZDOTDIR 重定向（见同目录 .zshrc）：接回全局 .zprofile。
# 用户自己设过 ZDOTDIR 时，原始目录在 USER_ZDOTDIR；否则回退 $HOME。
_agent_self=${${(%):-%x}:A:h}
_agent_orig=${USER_ZDOTDIR:-$HOME}
[[ ${_agent_orig:A} == $_agent_self ]] && _agent_orig=$HOME
if [[ -f $_agent_orig/.zprofile && ! ${_agent_orig:A}/.zprofile -ef ${${(%):-%x}:A} ]]; then
  source $_agent_orig/.zprofile
fi
unset _agent_orig _agent_self
