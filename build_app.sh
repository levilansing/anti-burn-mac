#!/bin/zsh
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")" && pwd)"
APP_NAME="AntiBurn"
BUNDLE_DIR="${ROOT_DIR}/build/${APP_NAME}.app"
CONTENTS_DIR="${BUNDLE_DIR}/Contents"
MACOS_DIR="${CONTENTS_DIR}/MacOS"
RESOURCES_DIR="${CONTENTS_DIR}/Resources"
SWIFT_MOD_CACHE="${TMPDIR:-/tmp}/swift-cache"

rm -rf "${BUNDLE_DIR}"
mkdir -p "${MACOS_DIR}" "${RESOURCES_DIR}"

echo "Compiling ${APP_NAME}..."
swiftc -module-cache-path "${SWIFT_MOD_CACHE}" \
    -O \
    -target arm64-apple-macosx14.0 \
    "${ROOT_DIR}"/Sources/AntiBurn/*.swift \
    -o "${MACOS_DIR}/${APP_NAME}"

echo "Rendering OLED Guard AppIcon.icns..."
ICON_GEN_BIN="${TMPDIR:-/tmp}/antiburn_icon_gen"
swiftc -module-cache-path "${SWIFT_MOD_CACHE}" "${ROOT_DIR}/scripts/generate_icon.swift" -o "${ICON_GEN_BIN}"
"${ICON_GEN_BIN}" "${RESOURCES_DIR}/AppIcon.icns"

cat > "${CONTENTS_DIR}/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key>
    <string>${APP_NAME}</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>com.levi.antiburn</string>
    <key>CFBundleName</key>
    <string>${APP_NAME}</string>
    <key>CFBundleDisplayName</key>
    <string>AntiBurn OLED Guard</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
</dict>
</plist>
EOF

plutil -lint "${CONTENTS_DIR}/Info.plist"

echo "Ad-hoc code signing ${APP_NAME}.app..."
codesign --force --deep --identifier com.levi.antiburn --sign - "${BUNDLE_DIR}"
codesign --verify --verbose=2 "${BUNDLE_DIR}"

LSREGISTER="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
if [[ -x "${LSREGISTER}" ]]; then
    "${LSREGISTER}" -f "${BUNDLE_DIR}" >/dev/null 2>&1 || true
fi

if [[ "${1:-}" == "--install" ]]; then
    echo "Installing to /Applications/${APP_NAME}.app..."
    rm -rf "/Applications/${APP_NAME}.app"
    cp -R "${BUNDLE_DIR}" "/Applications/${APP_NAME}.app"
    if [[ -x "${LSREGISTER}" ]]; then
        "${LSREGISTER}" -f "/Applications/${APP_NAME}.app" >/dev/null 2>&1 || true
    fi
    echo "Installed at /Applications/${APP_NAME}.app"
fi

echo "Built ${BUNDLE_DIR} successfully."
