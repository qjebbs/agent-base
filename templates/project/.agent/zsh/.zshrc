# agent-base：接入项目关联 zsh 配置（接回全局配置、挂容器入口命令与项目补全）。
# 项目自有 zsh 配置写在这里；下面一行接入 agent-base 项目关联配置（勿删）。
[[ -f "${${(%):-%x}:A:h}/.agent-base.zshrc" ]] && source "${${(%):-%x}:A:h}/.agent-base.zshrc"
