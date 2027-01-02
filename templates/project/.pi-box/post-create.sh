#!/usr/bin/env bash
# 项目自有配置（pibox init 不覆盖，可自由修改）。
# 项目初始化钩子（通用初始化之后调用）：同步语言依赖、修正项目卷属主。
# 失败会中止初始化（不写完成标记），下次 up 自动重跑。
set -euo pipefail
cd "${PI_BOX_REPO:?PI_BOX_REPO 未设置}"
# 示例（按语言替换）：
# sudo chown -R "$(id -u):$(id -g)" .venv
# uv sync --frozen
