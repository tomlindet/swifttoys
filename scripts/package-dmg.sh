#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
APP_NAME="SwiftToys"
BUNDLE_ID="${BUNDLE_ID:-com.lindet.swifttoys}"
ARCH="$(uname -m)"

cd "${ROOT_DIR}"

# Determine version from arg 1 (strips leading 'v') or Resources/Info.plist
if [[ -n "${1:-}" ]]; then
    VERSION="${1#v}"
else
    VERSION="$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "${ROOT_DIR}/Resources/Info.plist")"
fi

DIST_DIR="${ROOT_DIR}/dist"
DMG_NAME="${APP_NAME}-${VERSION}-${ARCH}.dmg"
DMG_PATH="${DIST_DIR}/${DMG_NAME}"
SHA_PATH="${DMG_PATH}.sha256"

STAGING_DIR="$(mktemp -d)"
cleanup() {
    rm -rf "${STAGING_DIR}"
}
trap cleanup EXIT

STAGED_APP="${STAGING_DIR}/${APP_NAME}.app"

echo "==> Building ${APP_NAME} v${VERSION} (${ARCH}) release binary..."
swift build -c release

BIN_PATH="$(swift build -c release --show-bin-path)/${APP_NAME}"
if [[ ! -x "${BIN_PATH}" ]]; then
    echo "Error: Built binary not found at ${BIN_PATH}" >&2
    exit 1
fi

echo "==> Assembling ${APP_NAME}.app..."
mkdir -p "${STAGED_APP}/Contents/MacOS" "${STAGED_APP}/Contents/Resources"
cp "${BIN_PATH}" "${STAGED_APP}/Contents/MacOS/${APP_NAME}"
cp "${ROOT_DIR}/Resources/Info.plist" "${STAGED_APP}/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString ${VERSION}" "${STAGED_APP}/Contents/Info.plist"
printf "APPL????" > "${STAGED_APP}/Contents/PkgInfo"

# Generate AppIcon.icns from assets/icon.svg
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
            iconutil -c icns "${ICONSET}" -o "${STAGED_APP}/Contents/Resources/AppIcon.icns" >/dev/null 2>&1 || true
        fi
    fi
    rm -rf "${TMP_ICON}"
fi

# Strip any extended attributes before signing
xattr -cr "${STAGED_APP}"

echo "==> Code signing..."
if [[ -n "${SIGN_IDENTITY:-}" ]]; then
    codesign --force --deep --options runtime \
        --sign "${SIGN_IDENTITY}" \
        --identifier "${BUNDLE_ID}" \
        "${STAGED_APP}"
    echo "    Signed with \"${SIGN_IDENTITY}\"."
else
    codesign --force --deep \
        --sign - \
        --identifier "${BUNDLE_ID}" \
        "${STAGED_APP}"
    echo "    Ad-hoc signed (-) for FOSS distribution."
fi

codesign --verify --deep --strict "${STAGED_APP}"

# Add /Applications drop-target symlink for drag-and-drop install
ln -s /Applications "${STAGING_DIR}/Applications"

echo "==> Packaging ${DMG_PATH}..."
mkdir -p "${DIST_DIR}"
rm -f "${DMG_PATH}" "${SHA_PATH}"

hdiutil create \
    -volname "${APP_NAME} ${VERSION}" \
    -srcfolder "${STAGING_DIR}" \
    -ov \
    -format UDZO \
    -imagekey zlib-level=9 \
    "${DMG_PATH}" >/dev/null

(cd "${DIST_DIR}" && shasum -a 256 "${DMG_NAME}" > "${SHA_PATH}")

DMG_SIZE="$(du -h "${DMG_PATH}" | awk '{print $1}')"
echo "==> Packaged successfully:"
echo "    DMG:    ${DMG_PATH} (${DMG_SIZE})"
echo "    SHA256: $(cat "${SHA_PATH}")"
