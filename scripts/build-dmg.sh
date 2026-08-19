#!/usr/bin/env bash
#
# Builds Myow in Release and packages it as a drag-to-install .dmg.
#
#   ./scripts/build-dmg.sh
#
# If a "Developer ID Application" certificate is installed, the app is signed
# with the hardened runtime and the script tells you how to notarize. Without
# one it still produces a working .dmg — see the note it prints at the end.

set -euo pipefail
cd "$(dirname "$0")/.."

PROJECT="MYOW.xcodeproj"
SCHEME="MYOW"
APP_NAME="Myow"
BUILD_DIR="build"
STAGE="$BUILD_DIR/dmg"
APP="$BUILD_DIR/app/$APP_NAME.app"
DMG="$BUILD_DIR/$APP_NAME.dmg"

rm -rf "$BUILD_DIR"
mkdir -p "$BUILD_DIR/app" "$STAGE"

echo "==> Building $APP_NAME (Release, universal)"
# ARCHS and ONLY_ACTIVE_ARCH are set here rather than left to the project:
# by default Xcode builds only the machine's own architecture, which quietly
# produces an arm64-only .dmg that Intel Macs cannot open at all.
xcodebuild \
  -project "$PROJECT" \
  -scheme "$SCHEME" \
  -configuration Release \
  -destination 'platform=macOS' \
  ARCHS="arm64 x86_64" \
  ONLY_ACTIVE_ARCH=NO \
  CONFIGURATION_BUILD_DIR="$PWD/$BUILD_DIR/app" \
  build | grep -E "error:|warning: .*\.swift|BUILD" || true

[ -d "$APP" ] || { echo "Build produced no app at $APP"; exit 1; }

# A universal binary is a release requirement, not a nicety — fail loudly
# rather than shipping something half the Macs out there can't run.
ARCHS_BUILT="$(lipo -archs "$APP/Contents/MacOS/$APP_NAME" 2>/dev/null || echo "")"
echo "==> Architectures: $ARCHS_BUILT"
case "$ARCHS_BUILT" in
  *arm64*x86_64*|*x86_64*arm64*) ;;
  *) echo "Expected a universal binary, got: $ARCHS_BUILT"; exit 1 ;;
esac

# --- Signing -----------------------------------------------------------------
# Gatekeeper only trusts a "Developer ID Application" certificate, which needs a
# paid Apple Developer account. Without one the app stays ad-hoc signed.
IDENTITY="$(security find-identity -v -p codesigning 2>/dev/null \
  | grep "Developer ID Application" | head -1 | sed -E 's/.*"(.*)".*/\1/' || true)"

DEV_CERT="$(security find-identity -v -p codesigning 2>/dev/null \
  | grep "Apple Development" | head -1 | sed -E 's/.*"(.*)".*/\1/' || true)"

if [ -n "$IDENTITY" ]; then
  echo "==> Signing with: $IDENTITY"
  codesign --force --deep --options runtime --timestamp \
           --sign "$IDENTITY" "$APP"
  codesign --verify --strict --verbose=2 "$APP"
  SIGNED=yes
elif [ -n "$DEV_CERT" ]; then
  # An "Apple Development" certificate is for running on your own machines. It
  # is NOT a distribution certificate: signing with it does not satisfy
  # Gatekeeper on anyone else's Mac, and it cannot be notarized. Ad-hoc is
  # honest and behaves identically for the person downloading it.
  echo "==> Found only a development certificate, which cannot be used for"
  echo "    distribution — leaving the ad-hoc signature"
  SIGNED=no
else
  echo "==> No Developer ID certificate found — leaving the ad-hoc signature"
  SIGNED=no
fi

# --- Package -----------------------------------------------------------------
echo "==> Packaging $DMG"
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"      # drag-to-install target

hdiutil create \
  -volname "$APP_NAME" \
  -srcfolder "$STAGE" \
  -ov -format UDZO \
  -quiet \
  "$DMG"

[ "$SIGNED" = yes ] && codesign --force --sign "$IDENTITY" "$DMG" || true

echo
echo "Done: $DMG ($(du -h "$DMG" | cut -f1))"
echo

if [ "$SIGNED" = yes ]; then
  cat <<'NOTE'
Next, notarize it so macOS opens it without warnings:

  xcrun notarytool store-credentials myow-notary \
      --apple-id "you@example.com" --team-id "TEAMID" \
      --password "app-specific-password"        # once

  xcrun notarytool submit build/Myow.dmg --keychain-profile myow-notary --wait
  xcrun stapler staple build/Myow.dmg
NOTE
else
  cat <<'NOTE'
This .dmg is NOT notarized, so macOS will refuse to open it on first launch
("Myow cannot be opened because the developer cannot be verified").

Whoever installs it has to right-click Myow.app once and choose Open, or run:

  xattr -dr com.apple.quarantine /Applications/Myow.app

To remove that friction you need a *Developer ID Application* certificate, which
only comes with the paid Apple Developer Program (99 USD/year). A free Apple ID
gives you an "Apple Development" certificate instead — that one only signs apps
for your own machines and cannot be notarized, so this script ignores it on
purpose.

Once enrolled: Xcode → Settings → Accounts → Manage Certificates → + →
Developer ID Application. Then re-run this script and follow the steps it prints.
NOTE
fi
