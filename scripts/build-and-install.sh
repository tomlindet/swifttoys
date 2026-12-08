#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
APP_NAME="SwiftToys"
BUNDLE_ID="${BUNDLE_ID:-com.lindet.swifttoys}"
CERT_NAME="${SIGN_IDENTITY:-SwiftToys Local Dev}"
LEGACY_CERT_NAMES=("PowerToys Local Dev" "Screenshot Local Dev")
BUILD_APP="${ROOT_DIR}/build/${APP_NAME}.app"
INSTALL_APP="/Applications/${APP_NAME}.app"

cd "${ROOT_DIR}"

echo "==> Building release binary..."
swift build -c release

BIN_PATH="$(swift build -c release --show-bin-path)/${APP_NAME}"
if [[ ! -x "${BIN_PATH}" ]]; then
    echo "Error: Built binary not found at ${BIN_PATH}" >&2
    exit 1
fi

echo "==> Assembling ${BUILD_APP}..."
rm -rf "${BUILD_APP}"
mkdir -p "${BUILD_APP}/Contents/MacOS" "${BUILD_APP}/Contents/Resources"

cp "${BIN_PATH}" "${BUILD_APP}/Contents/MacOS/${APP_NAME}"
cp "${ROOT_DIR}/Resources/Info.plist" "${BUILD_APP}/Contents/Info.plist"
printf "APPL????" > "${BUILD_APP}/Contents/PkgInfo"

# Generate AppIcon.icns from assets/icon.svg if qlmanage + iconutil succeed
if [[ -f "${ROOT_DIR}/assets/icon.svg" ]]; then
    TMP_ICON="$(mktemp -d)"
    if qlmanage -t -s 1024 -o "${TMP_ICON}" "${ROOT_DIR}/assets/icon.svg" >/dev/null 2>&1; then
        PNG_SRC="${TMP_ICON}/icon.svg.png"
        if [[ -f "${PNG_SRC}" ]]; then
            ICONSET="${TMP_ICON}/AppIcon.iconset"
            mkdir -p "${ICONSET}"
            for sz in 16 32 128 256 512; do
                sips -z ${sz} ${sz} "${PNG_SRC}" --out "${ICONSET}/icon_${sz}x${sz}.png" >/dev/null 2>&1 || true
                sz2=$((sz * 2))
                sips -z ${sz2} ${sz2} "${PNG_SRC}" --out "${ICONSET}/icon_${sz}x${sz}@2x.png" >/dev/null 2>&1 || true
            done
            iconutil -c icns "${ICONSET}" -o "${BUILD_APP}/Contents/Resources/AppIcon.icns" >/dev/null 2>&1 || true
        fi
    fi
    rm -rf "${TMP_ICON}"
fi

echo "==> Code signing..."
SELECTED_CERT=""
if security find-identity -v -p codesigning | grep -q "\"${CERT_NAME}\""; then
    SELECTED_CERT="${CERT_NAME}"
else
    for legacy in "${LEGACY_CERT_NAMES[@]}"; do
        if security find-identity -v -p codesigning | grep -q "\"${legacy}\""; then
            SELECTED_CERT="${legacy}"
            break
        fi
    done
fi

if [[ -n "${SELECTED_CERT}" ]]; then
    codesign --force --deep --options runtime \
        --sign "${SELECTED_CERT}" \
        --identifier "${BUNDLE_ID}" \
        "${BUILD_APP}"
    echo "    Signed with \"${SELECTED_CERT}\" (macOS permissions will persist across rebuilds)."
else
    codesign --force --deep \
        --sign - \
        --identifier "${BUNDLE_ID}" \
        "${BUILD_APP}"
    echo "    WARNING: No local code signing certificate found — used ad-hoc signing (-)."
    echo "    Run ./scripts/setup-cert.sh once so macOS remembers permissions across rebuilds."
fi

echo "==> Installing to ${INSTALL_APP}..."
pkill -x "${APP_NAME}" >/dev/null 2>&1 || true
sleep 0.2
rm -rf "${INSTALL_APP}"
cp -R "${BUILD_APP}" "${INSTALL_APP}"

echo "==> Installed ${INSTALL_APP}"
if [[ "${1:-}" == "--launch" ]]; then
    echo "==> Launching ${APP_NAME}..."
    open "${INSTALL_APP}"
else
    echo "    Launch with: open \"${INSTALL_APP}\""
fi
