#!/usr/bin/env bash
# Assembles SayingType.app by hand, because there is no Xcode on this machine and SwiftPM
# produces a bare executable rather than a bundle.
#
#   ./Scripts/make-app.sh                 # debug build into build/
#   ./Scripts/make-app.sh --release
#   CODESIGN_IDENTITY="Dictation Dev" ./Scripts/make-app.sh    # sign with a stable identity
#
# On signing: macOS ties Accessibility and Microphone grants to the signing identity. An
# ad-hoc signature (`-`) gets a fresh identity on every build, so every rebuild silently
# loses the permissions the user granted and the app stops being able to type or listen with
# no error to explain it. Create a stable self-signed identity once with
# Scripts/make-signing-cert.sh and pass it in CODESIGN_IDENTITY.
set -euo pipefail

cd "$(dirname "$0")/.."
# shellcheck source=env.sh
source Scripts/env.sh

CONFIG=debug
[ "${1:-}" = "--release" ] && CONFIG=release

APP_NAME="SayingType"
BUNDLE_ID="dev.sayingtype.SayingType"
VERSION="0.1.0"
OUT="build/$APP_NAME.app"

echo "building ($CONFIG)"
swift build -c "$CONFIG" --product "${APP_NAME}App"
BIN="$(swift build -c "$CONFIG" --product "${APP_NAME}App" --show-bin-path)/${APP_NAME}App"
[ -x "$BIN" ] || { echo "error: no executable at $BIN" >&2; exit 1; }

echo "assembling $OUT"
rm -rf "$OUT"
mkdir -p "$OUT/Contents/MacOS" "$OUT/Contents/Resources"
cp "$BIN" "$OUT/Contents/MacOS/$APP_NAME"

# The dictionaries and rules are user-facing configuration at the repository root rather
# than SwiftPM resources, so they are copied in here. At runtime the app prefers its bundle
# copy and falls back to the repository when run straight out of .build.
cp -R dictionary "$OUT/Contents/Resources/dictionary"
cp -R rules "$OUT/Contents/Resources/rules"

cat > "$OUT/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>$APP_NAME</string>
    <key>CFBundleDisplayName</key><string>$APP_NAME</string>
    <key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
    <key>CFBundleExecutable</key><string>$APP_NAME</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>$VERSION</string>
    <key>CFBundleVersion</key><string>$VERSION</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <!-- Menu-bar only: no Dock icon and no main window. -->
    <key>LSUIElement</key><true/>
    <!-- Shown verbatim in the system permission prompt, so it explains rather than asks. -->
    <key>NSMicrophoneUsageDescription</key>
    <string>Dictation transcribes your speech on this device. Audio never leaves your Mac.</string>
</dict>
</plist>
PLIST

# Not sandboxed, deliberately. Controlling another application through the Accessibility API
# and posting synthesised input do not work under App Sandbox, so the App Store is not a
# distribution route for this tool. Direct download or a Homebrew cask, notarised.
cat > build/SayingType.entitlements <<'ENT'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>com.apple.security.app-sandbox</key><false/>
    <key>com.apple.security.device.audio-input</key><true/>
    <key>com.apple.security.automation.apple-events</key><true/>
</dict>
</plist>
ENT

IDENTITY="${CODESIGN_IDENTITY:-}"
if [ -n "$IDENTITY" ]; then
    echo "signing with \"$IDENTITY\""
    codesign --force --deep --options runtime \
        --entitlements build/SayingType.entitlements \
        --sign "$IDENTITY" "$OUT"
else
    echo "signing ad-hoc"
    codesign --force --deep --entitlements build/SayingType.entitlements --sign - "$OUT"
    cat >&2 <<'WARN'

warning: this build is ad-hoc signed.
  macOS keys Accessibility and Microphone grants to the signing identity, and an ad-hoc
  signature changes on every build, so each rebuild will silently drop the permissions you
  granted. For day-to-day development create a stable identity once:

      ./Scripts/make-signing-cert.sh
      CODESIGN_IDENTITY="Dictation Dev" ./Scripts/make-app.sh

WARN
fi

codesign --verify --verbose=1 "$OUT" 2>&1 | sed 's/^/  /'
echo
echo "built $OUT"
echo "run it with: open $OUT"
