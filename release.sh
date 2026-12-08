#!/bin/bash
#
# Build, sign (Developer ID), notarize and staple FinderGo.
#
# Usage: ./release.sh
# Optional overrides:
#   TEAM_ID=... SIGN_IDENTITY=... ASC_PROFILE=... BUILD_DIR=...
#
set -euo pipefail
cd "$(dirname "$0")"

APP_NAME="FinderGo"
APPEX_NAME="FinderSyncExtension"
PROJECT="FinderGo.xcodeproj"
SCHEME="FinderGo"
CONFIGURATION="Release"
BUILD_DIR="${BUILD_DIR:-build}"
ARCHIVE="$BUILD_DIR/$APP_NAME.xcarchive"
APP="$ARCHIVE/Products/Applications/$APP_NAME.app"
APPEX="$APP/Contents/PlugIns/$APPEX_NAME.appex"
ENTITLEMENTS="$APPEX_NAME/$APPEX_NAME.entitlements"

TEAM_ID="${TEAM_ID:-NG744CF46S}"
SIGN_IDENTITY="${SIGN_IDENTITY:-Developer ID Application: Wang Fuqiang ($TEAM_ID)}"
ASC_PROFILE="${ASC_PROFILE:-mkdown}"

fail() { echo "error: $*" >&2; exit 1; }

# --- Preflight -------------------------------------------------------------

command -v xcodebuild >/dev/null || fail "xcodebuild not found"
command -v asc >/dev/null || fail "asc not found"

identities="$(security find-identity -v -p codesigning 2>/dev/null || true)"
grep -qF "$SIGN_IDENTITY" <<< "$identities" \
  || fail "signing identity not found: $SIGN_IDENTITY"

echo "Checking notarization credentials (asc profile: $ASC_PROFILE)..."
asc --profile "$ASC_PROFILE" notarization list --limit 1 --output json >/dev/null \
  || fail "asc profile '$ASC_PROFILE' cannot access the notarization API"

# --- Build (unsigned, universal) -------------------------------------------

rm -rf "$BUILD_DIR"
mkdir -p "$BUILD_DIR"

echo "Archiving $APP_NAME ($CONFIGURATION, arm64 + x86_64)..."
if ! xcodebuild archive \
  -project "$PROJECT" \
  -scheme "$SCHEME" \
  -configuration "$CONFIGURATION" \
  -destination "generic/platform=macOS" \
  -archivePath "$ARCHIVE" \
  CODE_SIGNING_ALLOWED=NO \
  ARCHS="arm64 x86_64" \
  ONLY_ACTIVE_ARCH=NO \
  -quiet > "$BUILD_DIR/archive.log" 2>&1; then
  tail -60 "$BUILD_DIR/archive.log" >&2
  fail "xcodebuild archive failed (full log: $BUILD_DIR/archive.log)"
fi

[ -d "$APP" ] || fail "built app not found at $APP"
[ -d "$APPEX" ] || fail "built app extension not found at $APPEX"

# --- Verify architecture and identifiers -----------------------------------

for binary in "$APP/Contents/MacOS/$APP_NAME" "$APPEX/Contents/MacOS/$APPEX_NAME"; do
  archs="$(lipo -archs "$binary")"
  echo "  $(basename "$binary"): $archs"
  grep -qw arm64 <<< "$archs" || fail "$binary is missing arm64"
  grep -qw x86_64 <<< "$archs" || fail "$binary is missing x86_64"
done

bundle_id="$(plutil -extract CFBundleIdentifier raw -o - "$APP/Contents/Info.plist")"
[ "$bundle_id" = "com.fujohnwang.FinderGo" ] || fail "unexpected bundle id: $bundle_id"

version="$(plutil -extract CFBundleShortVersionString raw -o - "$APP/Contents/Info.plist")"
build_number="$(plutil -extract CFBundleVersion raw -o - "$APP/Contents/Info.plist")"
dmg="$BUILD_DIR/$APP_NAME-$version-b$build_number.dmg"

# --- Sign (inside out) -----------------------------------------------------

echo "Signing with: $SIGN_IDENTITY"
codesign --force --sign "$SIGN_IDENTITY" --options runtime --timestamp \
  --entitlements "$ENTITLEMENTS" "$APPEX"
codesign --force --sign "$SIGN_IDENTITY" --options runtime --timestamp "$APP"

codesign --verify --deep --strict --verbose=2 "$APP"
codesign -dvvv "$APP" 2>&1 | grep -E "Authority=|TeamIdentifier=|Timestamp=|flags="

sign_info="$(codesign -dvv "$APP" 2>&1)"
grep -q "TeamIdentifier=$TEAM_ID" <<< "$sign_info" \
  || fail "app is not signed with team $TEAM_ID"
grep -q "flags=.*runtime" <<< "$sign_info" \
  || fail "hardened runtime is not enabled"
appex_entitlements="$(codesign -d --entitlements :- "$APPEX" 2>/dev/null)"
grep -q "com.apple.security.app-sandbox" <<< "$appex_entitlements" \
  || fail "app extension is missing the app-sandbox entitlement"

# --- Package DMG -----------------------------------------------------------

echo "Creating $dmg..."
rm -rf "$BUILD_DIR/dmg"
mkdir -p "$BUILD_DIR/dmg"
cp -R "$APP" "$BUILD_DIR/dmg/"
ln -s /Applications "$BUILD_DIR/dmg/Applications"
hdiutil create -quiet -volname "$APP_NAME" -srcfolder "$BUILD_DIR/dmg" -ov -format UDZO "$dmg" >/dev/null
codesign --force --sign "$SIGN_IDENTITY" --timestamp "$dmg"

# --- Notarize and staple ---------------------------------------------------

NOTARY_JSON="$BUILD_DIR/notarization.json"
echo "Submitting for notarization (this can take a few minutes)..."
if ! asc --profile "$ASC_PROFILE" notarization submit \
  --file "$dmg" --wait --timeout 1h --output json > "$NOTARY_JSON"; then
  submission_id="$(plutil -extract data.id raw -o - "$NOTARY_JSON" 2>/dev/null || \
    plutil -extract id raw -o - "$NOTARY_JSON" 2>/dev/null || true)"
  if [ -n "${submission_id:-}" ]; then
    echo "Notarization failed for submission $submission_id; fetching log..." >&2
    asc --profile "$ASC_PROFILE" notarization log --id "$submission_id" --fetch >&2 || true
  else
    cat "$NOTARY_JSON" >&2
  fi
  fail "notarization failed"
fi

submission_id="$(plutil -extract data.id raw -o - "$NOTARY_JSON" 2>/dev/null || true)"
result_status="$(plutil -extract data.attributes.status raw -o - "$NOTARY_JSON" 2>/dev/null || true)"
if [ -n "$result_status" ] && [ "$result_status" != "Accepted" ]; then
  asc --profile "$ASC_PROFILE" notarization log --id "$submission_id" --fetch >&2 || true
  fail "notarization status: $result_status"
fi
echo "Notarization accepted${submission_id:+ (submission $submission_id)}."

echo "Stapling ticket to DMG..."
xcrun stapler staple "$dmg"
xcrun stapler validate "$dmg"

echo "Verifying DMG signature..."
codesign --verify --verbose=2 "$dmg"

echo "Gatekeeper assessment:"
spctl --assess --type open --context context:primary-signature -vv "$dmg"

echo
echo "Done: $dmg"
