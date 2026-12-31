# agent-base：开发容器的 zsh 交互配置（提示符 / 别名 / 插件）
#
# 只服务开发容器：容器的 ~/.zshrc（由同目录 init-user-data.sh 生成）source 本文件。
# 与 zsh-history.zsh 分工：history 归那份，交互体验归本文件。
# 宿主侧不加载本文件——宿主有用户自己的 ~/.zshrc（oh-my-zsh 等）。

# ---- 提示符 ----
PROMPT="%~%(!.#.$) "

# ---- 常用别名 ----
case "$(uname -s)" in
  Linux)  alias ls='ls --color=auto' ;;
  Darwin) alias ls='ls -G' ;;
esac
alias ll='ls -lh'
alias la='ls -lha'
alias grep='grep --color=auto'

# ---- zsh 交互插件 ----
# 基础镜像由 apt 装到 /usr/share/...；缺了（换基础镜像）就跳过。
# syntax-highlighting 必须最后 source：它重绑 zle widget，要在其它配置之后才生效。
[[ -r /usr/share/zsh-autosuggestions/zsh-autosuggestions.zsh ]] && \
  source /usr/share/zsh-autosuggestions/zsh-autosuggestions.zsh
[[ -r /usr/share/zsh-syntax-highlighting/zsh-syntax-highlighting.zsh ]] && \
  source /usr/share/zsh-syntax-highlighting/zsh-syntax-highlighting.zsh
