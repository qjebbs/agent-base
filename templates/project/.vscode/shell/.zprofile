# 登录 shell 的 ZDOTDIR 重定向（见同目录 .zshrc）：接回全局 ~/.zprofile。
# 程序文件（agent-base 维护，勿手改）：agent init / agent up 会强制覆盖为最新版。
[[ -f $HOME/.zprofile ]] && source $HOME/.zprofile
