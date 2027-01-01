# herdr 服务辅助（容器侧脚本共用）：herdr server 是否在跑 / 拉起并等就绪。
# 被 entrypoint.sh（启动与看护）和 ensure-pi.sh（兜底拉起）source。

herdr_running() {
  case "$(herdr status 2>/dev/null || true)" in
    *"status: running"*) return 0 ;;
    *) return 1 ;;
  esac
}

# ensure_herdr_server [最多轮询次数，每次 0.2s，默认 75 即 15s]
# 不在跑就在后台拉起并等到就绪；已在跑直接返回 0。
ensure_herdr_server() {
  local tries="${1:-75}" i=0
  herdr_running && return 0
  if command -v setsid >/dev/null 2>&1; then
    setsid herdr server >/dev/null 2>&1 </dev/null &
  else
    herdr server >/dev/null 2>&1 &
  fi
  while [ "$i" -lt "$tries" ]; do
    herdr_running && return 0
    sleep 0.2
    i=$((i + 1))
  done
  return 1
}
