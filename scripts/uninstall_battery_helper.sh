#!/usr/bin/env bash
set -euo pipefail

LABEL="com.loongclaw.island.batteryhelper"
DST_BIN="/Library/PrivilegedHelperTools/${LABEL}"
DST_PLIST="/Library/LaunchDaemons/${LABEL}.plist"

echo "[uninstall] 停止系统服务 ${LABEL}（将触发 SIGTERM 自动恢复默认充电）..."
sudo launchctl bootout "system/${LABEL}" 2>/dev/null || true
sleep 0.6

echo "[uninstall] 移除 ${DST_PLIST} 与 ${DST_BIN}..."
sudo rm -f "${DST_PLIST}" "${DST_BIN}"

if sudo launchctl print "system/${LABEL}" >/dev/null 2>&1; then
    echo "[warn] 系统服务 ${LABEL} 仍在运行，请检查后再确认充电状态。" >&2
    exit 1
fi

if [[ -e "${DST_PLIST}" || -e "${DST_BIN}" ]]; then
    echo "[warn] Helper 文件仍有残留，请手动检查：${DST_PLIST} / ${DST_BIN}" >&2
    exit 1
fi

echo "[done] 已卸载 LoongIsland 电池 Helper 并清理残留文件（服务已退出，默认充电恢复指令已随 SIGTERM 触发；如插电未恢复充电，请重新插拔电源或重启 Mac）。"
