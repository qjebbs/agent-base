# agent-base 基础镜像：Node + 常用开发命令行工具 + 用户 pi。
#
# 只装稳定的系统层。pi / herdr 在共享工具卷（见 scripts/ensure-tools.sh），
# 通用脚本不烤进镜像（宿主把本仓库只读挂到 /opt/agent-base）。升级工具或改脚本
# 都不需要重建 base 或上层项目镜像。
FROM node:24-trixie-slim

# 国内 apt 源：按 阿里云 → 中科大 → 清华 → Debian 官方 顺序自动挑一个能拿到主索引的；
# apt-get update 部分索引失败时只告警不报错，所以用 apt-cache show 实测主索引。
RUN set -eu; \
    ok=0; \
    for mirror in \
        "https://mirrors.aliyun.com" \
        "https://mirrors.ustc.edu.cn" \
        "https://mirrors.tuna.tsinghua.edu.cn" \
        "http://deb.debian.org"; do \
        for f in /etc/apt/sources.list.d/debian.sources /etc/apt/sources.list; do \
            [ -f "$f" ] || continue; \
            sed -i -E \
                -e "s#https?://(mirrors\.aliyun\.com|mirrors\.ustc\.edu\.cn|mirrors\.tuna\.tsinghua\.edu\.cn|deb\.debian\.org|security\.debian\.org)#$mirror#g" \
                "$f"; \
        done; \
        echo "==> apt 源：$mirror" >&2; \
        if apt-get -o Acquire::Retries=2 -o Acquire::http::Timeout=15 -o Acquire::https::Timeout=15 update \
           && apt-cache show build-essential >/dev/null 2>&1; then \
            ok=1; break; \
        fi; \
    done; \
    [ "$ok" -eq 1 ] || { echo "ERROR: 所有 apt 源都拿不到索引（网络问题），无法继续构建。" >&2; exit 1; }; \
    DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
        build-essential \
        ca-certificates \
        curl \
        diffutils \
        dnsutils \
        file \
        git \
        git-lfs \
        iproute2 \
        iputils-ping \
        jq \
        less \
        libatomic1 \
        lsof \
        netcat-openbsd \
        openssh-client \
        pkg-config \
        procps \
        psmisc \
        ripgrep \
        sqlite3 \
        sudo \
        tar \
        tzdata \
        unzip \
        util-linux \
        vim \
        zsh \
        zsh-autosuggestions \
        zsh-syntax-highlighting \
    && rm -rf /var/lib/apt/lists/*

ENV LANG=C.UTF-8 \
    LC_ALL=C.UTF-8

# 固定开发用户（UID 1000，zsh，免密 sudo）：上层项目不再改用户名。
# node 官方镜像自带 UID 1000 的 node 用户：改名并移动家目录到 /home/pi，
# 保留 UID 1000（与 Mac 侧文件属主映射一致）；没有 UID 1000 用户时直接新建。
ARG USERNAME=pi
RUN set -eu; \
    existing="$(getent passwd 1000 | cut -d: -f1 || true)"; \
    if [ -n "$existing" ] && [ "$existing" != "${USERNAME}" ]; then \
        usermod -l "${USERNAME}" -d "/home/${USERNAME}" -m -s /bin/zsh "$existing"; \
        existing_group="$(getent group 1000 | cut -d: -f1 || true)"; \
        if [ -n "$existing_group" ] && [ "$existing_group" != "${USERNAME}" ]; then \
            groupmod -n "${USERNAME}" "$existing_group"; \
        fi; \
    elif [ -z "$existing" ]; then \
        useradd --create-home --uid 1000 --shell /bin/zsh "${USERNAME}"; \
    fi; \
    echo "${USERNAME} ALL=(ALL) NOPASSWD: ALL" > "/etc/sudoers.d/${USERNAME}"; \
    chmod 0440 "/etc/sudoers.d/${USERNAME}"

USER ${USERNAME}
ENV PATH="/home/${USERNAME}/.local/bin:${PATH}" \
    NPM_CONFIG_REGISTRY=https://registry.npmmirror.com

# 命名卷首次挂载时继承镜像内目录的属主（否则新卷 root 所有，pi 写不进）。
# .local 挂共享工具卷（pi/herdr），.agent-data 挂项目卷，.agent-shared 挂宿主共享配置目录。
RUN mkdir -p \
    /home/${USERNAME}/.local/bin \
    /home/${USERNAME}/.cache \
    /home/${USERNAME}/.agent-data/pi-agent \
    /home/${USERNAME}/.agent-data/ssh \
    /home/${USERNAME}/.agent-data/zsh-history \
    /home/${USERNAME}/.agent-shared \
    /home/${USERNAME}/.pi
