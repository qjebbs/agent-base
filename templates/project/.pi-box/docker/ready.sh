#!/usr/bin/env bash
# 项目自有配置（pibox init 不覆盖，可自由修改）。
# 项目就绪判据（容器内执行）：依赖齐全返回 0，否则非 0（up 会自动重跑 post-create）。
set -euo pipefail
cd "${PI_BOX_REPO:?PI_BOX_REPO 未设置}"
# 示例（按语言替换）：
# [ -x .venv/bin/python ] && .venv/bin/python -c ''
exit 0
