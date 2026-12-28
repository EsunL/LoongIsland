#!/usr/bin/env bash
# Lightweight Antigravity -> LoongIsland lifecycle notifier (non-blocking, fail-open).
EVENT="${1:-Stop}"
PAYLOAD="$(cat 2>/dev/null || true)"

# Always emit valid protojson output immediately so Antigravity never blocks.
if [[ "${EVENT}" == "Stop" ]]; then
  printf '%s\n' '{"decision":""}'
else
  printf '%s\n' '{}'
fi

# Fire-and-forget POST to local loopback LoongIsland receiver.
# Uses a single stable id ("antigravity") so Swarm workers & subagents never spam duplicate rows.
(
  if [[ "${EVENT}" == "PreInvocation" ]]; then
    STATE="running"
    TITLE="Antigravity 执行中"
    DETAIL="思考 / 调用工具"
  else
    STATE="done"
    TITLE="Antigravity 已完成"
    DETAIL="本轮任务已结束"
  fi

  JSON="$(/usr/bin/python3 -c '
import json, sys
print(json.dumps({
    "id": "antigravity",
    "source": "antigravity",
    "title": sys.argv[1],
    "detail": sys.argv[2],
    "state": sys.argv[3],
    "appBundleId": "com.google.antigravity"
}))
' "${TITLE}" "${DETAIL}" "${STATE}" 2>/dev/null)" || exit 0

  CURL_HEADERS=(-H "Content-Type: application/json")
  TOKEN_FILE="${HOME}/.config/loongisland/token"
  if [[ -f "${TOKEN_FILE}" ]]; then
    TOKEN_VAL="$(tr -d '[:space:]' < "${TOKEN_FILE}" 2>/dev/null || true)"
    if [[ -n "${TOKEN_VAL}" ]]; then
      CURL_HEADERS+=(-H "X-LoongIsland-Token: ${TOKEN_VAL}")
    fi
  fi

  /usr/bin/curl -sf --max-time 0.35 \
    "${CURL_HEADERS[@]}" \
    -X POST \
    -d "${JSON}" \
    "http://127.0.0.1:19820/api/event" >/dev/null 2>&1 || true
) </dev/null >/dev/null 2>&1 &

exit 0
