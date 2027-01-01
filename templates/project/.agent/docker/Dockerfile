# 项目镜像：在 agent-base（Node + 常用 CLI）之上只装本项目语言工具链。
# 项目自有配置（agent init 不覆盖，可自由修改）。
# 约定：base 固定 USER pi（UID 1000）；装系统包前切 USER root，装完切回 USER pi。
# 不要在项目镜像里覆盖 ENTRYPOINT/CMD/USER；容器入口与挂载由 agent-base 统一管理。
ARG BASE_IMAGE=agent-base:1
FROM ${BASE_IMAGE}

# 按语言替换下面的示例：
# USER root
# RUN apt-get update \
#     && apt-get install -y --no-install-recommends <packages> \
#     && rm -rf /var/lib/apt/lists/*
# USER pi
