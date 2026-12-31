# agent-base：开发容器的 zsh history 配置（单一事实源）
#
# 只服务开发容器：容器的 ~/.zshrc（由同目录 init-user-data.sh 生成）source 本文件。
#
# 为什么容器需要这个文件（而不是靠 oh-my-zsh）：
#   - 本次决定只做 history、不做全套复刻：容器不装 oh-my-zsh。
#   - zsh 裸默认 HISTFILE 为空、SAVEHIST=0 —— 历史完全不落盘（zsh 5.9 实测）。
#   - 宿主的「history 能力」实际来自 oh-my-zsh 的 lib/history.zsh（HISTFILE/HISTSIZE/SAVEHIST
#     + 一组 setopt）；本文件复刻那组选项。
#   - 另有 inc_append_history：没有它，历史要到 shell 退出才写盘；
#     每条命令立即追加 + share_history（每次提示符前从文件重载），多 shell 下检索才实时。
#
# 持久化：
#   ~/.zsh_history 是指向项目卷内 ~/.agent-data/zsh-history/zsh_history 的符号链接
#   （由同目录 init-user-data.sh 建立），容器重建历史不丢。

# 调用方已设置 HISTFILE（如 ZDOTDIR 重定向）时尊重之；否则用共享约定路径
[[ -z "$HISTFILE" ]] && HISTFILE="$HOME/.zsh_history"

# 守护：历史文件存在但不是可写普通文件（挂载点/符号链接配置错误），
# 不静默丢历史——回退容器本地路径并显式告警
# （AGENTS.md：静默失败是最贵的错误）。注意 -f/-w 会跟随符号链接，持久化链接不受影响。
if [[ -e "$HISTFILE" && ( ! -f "$HISTFILE" || ! -w "$HISTFILE" ) ]]; then
    _agent_hist_bad="$HISTFILE"
    HISTFILE="$HOME/.zsh_history.local"
    print -u2 "WARNING: history 文件 $_agent_hist_bad 不是可写普通文件，回退本地 $HISTFILE（该回退文件同样不持久，请检查卷挂载/符号链接）"
    unset _agent_hist_bad
fi

# 数值与 oh-my-zsh lib/history.zsh 的口径一致，两边表现相同
HISTSIZE=50000
SAVEHIST=10000

setopt extended_history        # HISTFILE 里记录时间戳
setopt hist_expire_dups_first  # 超容量时优先淘汰重复条目
setopt hist_ignore_dups        # 连续重复的命令不记录
setopt hist_ignore_space       # 空格开头的命令不记录
setopt hist_verify             # ! 历史展开执行前先展示展开结果
setopt inc_append_history      # 每条命令立即追加进文件（多 shell 实时共享的前提）
setopt share_history           # 每次提示符前从 HISTFILE 重载（多 shell 共享）