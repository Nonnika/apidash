#!/usr/bin/env bash
#
# Build, ad-hoc sign, and package API Dash for macOS.
#
# Usage:
#   ./scripts/package_macos_dmg.sh            # build + sign + DMG
#   ./scripts/package_macos_dmg.sh --zip      # also create a .zip archive
#   ./scripts/package_macos_dmg.sh --skip-build
#
# Outputs (in dist/):
#   API Dash.app
#   API-Dash-<version>-macos.dmg (+ .sha256)
#   API-Dash-<version>-macos.zip (+ .sha256, with --zip)
#   README.txt
#
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

APP_NAME="API Dash"
DIST_DIR="$ROOT_DIR/dist"
RELEASE_DIR="$ROOT_DIR/build/macos/Build/Products/Release"
BUILD=1
MAKE_ZIP=0

usage() {
  sed -n '2,14p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
}

for arg in "$@"; do
  case "$arg" in
    --skip-build) BUILD=0 ;;
    --zip) MAKE_ZIP=1 ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Unknown option: $arg" >&2; usage >&2; exit 2 ;;
  esac
done

if ! command -v flutter >/dev/null 2>&1; then
  echo "error: flutter is not on PATH" >&2
  exit 1
fi

VERSION="$(awk '/^version:/ {print $2; exit}' pubspec.yaml | tr -d '"' | cut -d+ -f1)"
if [[ -z "$VERSION" ]]; then
  echo "error: could not read version from pubspec.yaml" >&2
  exit 1
fi

if (( BUILD )); then
  # Flutter needs full Xcode; fall back to /Applications/Xcode.app when
  # xcode-select still points at CommandLineTools.
  if [[ -d /Applications/Xcode.app/Contents/Developer ]] && ! xcode-select -p 2>/dev/null | grep -q '/Xcode.app/'; then
    export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
    echo "==> Using Xcode at $DEVELOPER_DIR"
  fi
  echo "==> Building API Dash for macOS (release)..."
  flutter build macos --release
fi

APP_SRC="$(find "$RELEASE_DIR" -maxdepth 1 -type d -name '*.app' -print -quit)"
if [[ -z "$APP_SRC" || ! -d "$APP_SRC" ]]; then
  echo "error: no .app found in $RELEASE_DIR. Run without --skip-build first." >&2
  exit 1
fi

WORK_DIR="$(mktemp -d)"
trap 'rm -rf "$WORK_DIR"' EXIT
STAGE_DIR="$WORK_DIR/dmg"
APP_STAGE="$STAGE_DIR/$APP_NAME.app"
mkdir -p "$STAGE_DIR"

echo "==> Ad-hoc signing $APP_NAME.app..."
ditto "$APP_SRC" "$APP_STAGE"
codesign --force --deep --sign - "$APP_STAGE"
codesign --verify --deep --strict "$APP_STAGE"

mkdir -p "$DIST_DIR"
rm -rf "$DIST_DIR/$APP_NAME.app"
ditto "$APP_STAGE" "$DIST_DIR/$APP_NAME.app"

# Classic drag-to-install DMG layout: app + Applications shortcut.
ln -s /Applications "$STAGE_DIR/Applications"

DMG_NAME="API-Dash-${VERSION}-macos.dmg"
DMG_PATH="$DIST_DIR/$DMG_NAME"
rm -f "$DMG_PATH" "$DMG_PATH.sha256"

echo "==> Creating $DMG_NAME..."
hdiutil create -quiet -volname "$APP_NAME" -srcfolder "$STAGE_DIR" -ov -format UDZO "$DMG_PATH"
hdiutil verify -quiet "$DMG_PATH"
(cd "$DIST_DIR" && shasum -a 256 "$DMG_NAME" > "$DMG_NAME.sha256")

ARTIFACTS=("$DMG_NAME")

if (( MAKE_ZIP )); then
  ZIP_NAME="API-Dash-${VERSION}-macos.zip"
  ZIP_PATH="$DIST_DIR/$ZIP_NAME"
  rm -f "$ZIP_PATH" "$ZIP_PATH.sha256"
  echo "==> Creating $ZIP_NAME..."
  ditto -c -k --sequesterRsrc --keepParent "$APP_STAGE" "$ZIP_PATH"
  (cd "$DIST_DIR" && shasum -a 256 "$ZIP_NAME" > "$ZIP_NAME.sha256")
  ARTIFACTS+=("$ZIP_NAME")
fi

cat > "$DIST_DIR/README.txt" <<EOF
API Dash ${VERSION} - macOS build
=================================

Artifacts in this folder:
  - ${APP_NAME}.app
  - ${DMG_NAME} (drag ${APP_NAME} to Applications)
$( (( MAKE_ZIP )) && printf '  - API-Dash-%s-macos.zip\n' "$VERSION" )

The app is ad-hoc signed, not notarized. On first launch, right-click the app
and choose "Open", or run:
  xattr -dr com.apple.quarantine "/Applications/${APP_NAME}.app"

Rebuild with:
  ./scripts/package_macos_dmg.sh
EOF

echo ""
echo "macOS artifacts are ready in dist/:"
for a in "${ARTIFACTS[@]}"; do
  echo "  - dist/$a"
  echo "    sha256: $(awk '{print $1}' "$DIST_DIR/$a.sha256")"
done
echo "  - dist/$APP_NAME.app"
echo ""
echo "Install: open \"dist/$DMG_NAME\" and drag $APP_NAME to Applications."
