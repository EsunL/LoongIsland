#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
APP_NAME="LoongIsland"
HELPER_NAME="LoongIslandBatteryHelper"
HELPER_PLIST_LABEL="com.loongclaw.island.batteryhelper"
APP_BUNDLE="${PROJECT_DIR}/build/${APP_NAME}.app"
CONTENTS_DIR="${APP_BUNDLE}/Contents"
MACOS_DIR="${CONTENTS_DIR}/MacOS"
RESOURCES_DIR="${CONTENTS_DIR}/Resources"
LAUNCH_SERVICES_DIR="${CONTENTS_DIR}/Library/LaunchServices"
LAUNCH_DAEMONS_DIR="${CONTENTS_DIR}/Library/LaunchDaemons"

cd "${PROJECT_DIR}"

echo "[build] Compiling ${APP_NAME} and ${HELPER_NAME} (release)..."
swift build -c release

BIN_DIR="$(swift build -c release --show-bin-path)"
BIN_PATH="${BIN_DIR}/${APP_NAME}"
HELPER_PATH="${BIN_DIR}/${HELPER_NAME}"

if [[ ! -f "${BIN_PATH}" ]]; then
    echo "[error] Built binary not found at: ${BIN_PATH}" >&2
    exit 1
fi
if [[ ! -f "${HELPER_PATH}" ]]; then
    echo "[error] Built helper binary not found at: ${HELPER_PATH}" >&2
    exit 1
fi

echo "[bundle] Assembling ${APP_BUNDLE}..."
rm -rf "${APP_BUNDLE}"
mkdir -p "${MACOS_DIR}" "${RESOURCES_DIR}" "${LAUNCH_SERVICES_DIR}" "${LAUNCH_DAEMONS_DIR}"

cp "${BIN_PATH}" "${MACOS_DIR}/${APP_NAME}"
chmod +x "${MACOS_DIR}/${APP_NAME}"

cp "${HELPER_PATH}" "${LAUNCH_SERVICES_DIR}/${HELPER_NAME}"
chmod +x "${LAUNCH_SERVICES_DIR}/${HELPER_NAME}"

if [[ -f "${PROJECT_DIR}/assets/AppIcon.icns" ]]; then
    cp "${PROJECT_DIR}/assets/AppIcon.icns" "${RESOURCES_DIR}/AppIcon.icns"
fi

cat > "${CONTENTS_DIR}/Info.plist" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>zh_CN</string>
    <key>CFBundleExecutable</key>
    <string>LoongIsland</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>com.loongclaw.island</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>LoongIsland</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>4.9.0</string>
    <key>CFBundleVersion</key>
    <string>49</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSAppleEventsUsageDescription</key>
    <string>LoongIsland 需要通过 Apple Events 读取和控制 Apple Music 或 Spotify 的当前播放信息（仅在对应应用已运行时访问，不会自动启动）。</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
</dict>
</plist>
EOF

cat > "${LAUNCH_DAEMONS_DIR}/${HELPER_PLIST_LABEL}.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>${HELPER_PLIST_LABEL}</string>
    <key>BundleProgram</key>
    <string>Contents/Library/LaunchServices/${HELPER_NAME}</string>
    <key>MachServices</key>
    <dict>
        <key>${HELPER_PLIST_LABEL}</key>
        <true/>
    </dict>
    <key>AssociatedBundleIdentifiers</key>
    <array>
        <string>com.loongclaw.island</string>
    </array>
</dict>
</plist>
EOF

echo "[plist] Validating Info.plist and helper LaunchDaemon plist..."
plutil -lint "${CONTENTS_DIR}/Info.plist"
plutil -lint "${LAUNCH_DAEMONS_DIR}/${HELPER_PLIST_LABEL}.plist"

echo "[sign] Ad-hoc signing ${APP_BUNDLE}..."
codesign --force --sign - "${LAUNCH_SERVICES_DIR}/${HELPER_NAME}"
codesign --force --deep --sign - "${APP_BUNDLE}"
codesign --verify --deep --strict "${APP_BUNDLE}"

echo "[done] Built and signed: ${APP_BUNDLE}"
