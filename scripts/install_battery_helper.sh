#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"

LABEL="com.loongclaw.island.batteryhelper"
SRC_BIN="${PROJECT_DIR}/build/LoongIsland.app/Contents/Library/LaunchServices/LoongIslandBatteryHelper"
APP_BUNDLE_INSTALLED="/Applications/LoongIsland.app"
APP_BUNDLE_BUILD="${PROJECT_DIR}/build/LoongIsland.app"
DST_BIN="/Library/PrivilegedHelperTools/${LABEL}"
DST_PLIST="/Library/LaunchDaemons/${LABEL}.plist"

if [[ ! -f "${SRC_BIN}" ]]; then
    echo "[error] 未找到 Helper 二进制：${SRC_BIN}" >&2
    echo "        请先运行: bash scripts/build_app.sh" >&2
    exit 1
fi

if [[ -d "${APP_BUNDLE_INSTALLED}" ]]; then
    TARGET_APP="${APP_BUNDLE_INSTALLED}"
elif [[ -d "${APP_BUNDLE_BUILD}" ]]; then
    TARGET_APP="${APP_BUNDLE_BUILD}"
else
    echo "[error] 未找到 LoongIsland.app（请先安装到 /Applications 或运行 build_app.sh）" >&2
    exit 1
fi

ALLOWED_CDHASH="$(codesign -dvvv "${TARGET_APP}" 2>&1 | awk -F= '/^CDHash=/{print tolower($2); exit}')"
if [[ ! "${ALLOWED_CDHASH}" =~ ^[0-9a-f]{40,64}$ ]]; then
    echo "[error] 无法提取有效的 CDHash：${TARGET_APP}" >&2
    exit 1
fi
echo "[security] 已锁定允许连接的客户端 CDHash: ${ALLOWED_CDHASH}"

TMP_PLIST="$(mktemp -t "${LABEL}.XXXXXX.plist")"
trap 'rm -f "${TMP_PLIST}"' EXIT

cat > "${TMP_PLIST}" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>${LABEL}</string>
    <key>ProgramArguments</key>
    <array>
        <string>${DST_BIN}</string>
    </array>
    <key>EnvironmentVariables</key>
    <dict>
        <key>LOONGISLAND_ALLOWED_CDHASH</key>
        <string>${ALLOWED_CDHASH}</string>
    </dict>
    <key>MachServices</key>
    <dict>
        <key>${LABEL}</key>
        <true/>
    </dict>
    <key>RunAtLoad</key>
    <true/>
</dict>
</plist>
EOF

echo "[plist] 校验 LaunchDaemon 描述文件..."
plutil -lint "${TMP_PLIST}"

echo "[install] 卸载旧的 ${LABEL}（如存在）..."
sudo launchctl bootout "system/${LABEL}" 2>/dev/null || true

echo "[install] 安装二进制到 ${DST_BIN}..."
sudo install -o root -g wheel -m 0755 "${SRC_BIN}" "${DST_BIN}"

echo "[install] 安装描述文件到 ${DST_PLIST}..."
sudo install -o root -g wheel -m 0644 "${TMP_PLIST}" "${DST_PLIST}"

echo "[install] 启动系统服务 ${LABEL}..."
sudo launchctl bootstrap system "${DST_PLIST}"

echo "[done] 安装完成！请在 LoongIsland 电池详情页点击「刷新检测」。"
