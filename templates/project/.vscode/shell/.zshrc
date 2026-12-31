# agent-base：接入项目关联 zsh 配置（接回全局、挂容器入口命令与项目补全）。
# 项目自有 zsh 配置可继续写在本文件；agent init 只追加/保留下面这一行调用，不覆盖你的内容。
[[ -f "${${(%):-%x}:A:h}/.agent-base.zshrc" ]] && source "${${(%):-%x}:A:h}/.agent-base.zshrc"
