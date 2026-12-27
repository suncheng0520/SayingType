#!/usr/bin/env bash
# Assembles SayingType.app by hand, because the build is SwiftPM-only and SwiftPM produces a
# bare executable rather than a bundle.
#
#   ./Scripts/make-app.sh                 # optimised build into build/
#   ./Scripts/make-app.sh --debug         # unoptimised, for a debugger
#   CODESIGN_IDENTITY="Dictation Dev" ./Scripts/make-app.sh    # sign with a stable identity
#
# Optimised by default since the Qwen3-ASR engine arrived. That engine's arithmetic is MLX,
# which is compiled here as part of the build, and unoptimised it took 0.77 s a sentence
# against 0.23 s. A debug build of the app is one a person would find slow and not know why.
#
# On signing: macOS ties Accessibility and Microphone grants to the signing identity. An
# ad-hoc signature (`-`) gets a fresh identity on every build, so every rebuild silently
# loses the permissions the user granted and the app stops being able to type or listen with
# no error to explain it. Create a stable self-signed identity once with
# Scripts/make-signing-cert.sh and pass it in CODESIGN_IDENTITY.
set -euo pipefail

cd "$(dirname "$0")/.."

CONFIG=release
[ "${1:-}" = "--debug" ] && CONFIG=debug

APP_NAME="SayingType"
BUNDLE_ID="dev.sayingtype.SayingType"
VERSION="0.1.0"
OUT="build/$APP_NAME.app"

# Checked before anything is built. Signing is the last step, so a missing identity used to
# fail after the bundle had already been assembled: the error scrolled past in build output,
# the half-signed bundle stayed on disk, and `open build/SayingType.app` still launched it
# under whatever identity the linker had given it. The app then could not type at the cursor
# and said only that it lacked Accessibility, which was true and did not explain itself.
IDENTITY="${CODESIGN_IDENTITY:-}"
if [ -n "$IDENTITY" ] && ! security find-identity -v -p codesigning | grep -qF "$IDENTITY"; then
    cat >&2 <<ERR
error: no code-signing identity named "$IDENTITY" is in your keychain.

  Nothing was built, because a build signed with an identity that does not exist would be
  worse than no build: it would run, and it would silently lose its permissions.

  Create the identity:
      ./Scripts/make-signing-cert.sh

  Then import it, which asks for your password:
      security import build/signing/identity.p12 \\
          -k ~/Library/Keychains/login.keychain-db -P "" -T /usr/bin/codesign
      security add-trusted-cert -d -r trustRoot \\
          -k ~/Library/Keychains/login.keychain-db build/signing/cert.pem

  Confirm it took, and run this again:
      ./Scripts/make-signing-cert.sh --check
ERR
    exit 1
fi

echo "building ($CONFIG)"
swift build -c "$CONFIG" --product "${APP_NAME}App"
BIN_DIR="$(swift build -c "$CONFIG" --product "${APP_NAME}App" --show-bin-path)"
BIN="$BIN_DIR/${APP_NAME}App"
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

# The icon. A Mac's icon file holds ten sizes, and they are made here from the one master
# that Scripts/make-mac-icon.swift drew from the logo. `sips` and `iconutil` come with
# macOS, so this adds nothing to install. The app has no Dock icon; this is what Finder,
# the privacy lists in System Settings and the system's permission prompts show.
ICON_MASTER="branding/mac/AppIcon-1024.png"
if [ ! -f "$ICON_MASTER" ]; then
    echo "error: no icon master at $ICON_MASTER; run: swift Scripts/make-mac-icon.swift" >&2
    rm -rf "$OUT"
    exit 1
fi
ICONSET="build/AppIcon.iconset"
rm -rf "$ICONSET"
mkdir -p "$ICONSET"
for size in 16 32 128 256 512; do
    double=$((size * 2))
    sips -z "$size" "$size" "$ICON_MASTER" --out "$ICONSET/icon_${size}x${size}.png" >/dev/null
    sips -z "$double" "$double" "$ICON_MASTER" \
        --out "$ICONSET/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$OUT/Contents/Resources/AppIcon.icns"
rm -rf "$ICONSET"

# MLX's GPU kernels are Metal shaders, compiled by the build into a resource bundle that sits
# beside the executable. MLX looks for that bundle in the app's Resources at run time, and
# without it the Qwen3-ASR engine fails the first time it touches the GPU. Checked for, not
# assumed: the bundle is only produced when Xcode's Metal Toolchain component is installed.
MLX_BUNDLE="$BIN_DIR/mlx-swift_Cmlx.bundle"
if [ ! -f "$MLX_BUNDLE/Contents/Resources/default.metallib" ]; then
    cat >&2 <<ERR
error: the build produced no Metal library for MLX at
  $MLX_BUNDLE

  The Qwen3-ASR engine cannot run without it. Xcode builds it only when the Metal Toolchain
  component is installed:
      xcodebuild -downloadComponent MetalToolchain
ERR
    rm -rf "$OUT"
    exit 1
fi
cp -R "$MLX_BUNDLE" "$OUT/Contents/Resources/"

# The table of phrases that Simplified text is converted with is a resource of the core,
# and the build puts its bundle beside the executable too. Without it the app still
# converts, by the system's rules alone, and writes 重復 for 重複 with nothing to say why;
# so its absence stops the build here.
CORE_BUNDLE="$BIN_DIR/${APP_NAME}_${APP_NAME}Core.bundle"
if [ ! -f "$CORE_BUNDLE/Contents/Resources/opencc/STPhrases.txt" ]; then
    echo "error: the build produced no phrase table at $CORE_BUNDLE" >&2
    rm -rf "$OUT"
    exit 1
fi
cp -R "$CORE_BUNDLE" "$OUT/Contents/Resources/"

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
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundleShortVersionString</key><string>$VERSION</string>
    <key>CFBundleVersion</key><string>$VERSION</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <!-- Menu-bar only: no Dock icon and no main window. -->
    <key>LSUIElement</key><true/>
    <!-- Shown verbatim in the system permission prompt, so it explains rather than asks. -->
    <key>NSMicrophoneUsageDescription</key>
    <string>Dictation transcribes your speech on this device. Audio never leaves your Mac.</string>
    <key>NSSpeechRecognitionUsageDescription</key>
    <string>Used only for on-device recognition when you choose the built-in engine. SayingType requires on-device recognition, so audio is never sent to Apple.</string>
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

# If signing fails the bundle is deleted. An unsigned or part-signed bundle left on disk is
# the one outcome worse than no bundle, because it launches and then misbehaves in a way that
# looks like a bug in the app rather than a failed build.
trap '[ -d "$OUT" ] && rm -rf "$OUT"; echo "error: signing failed; $OUT removed" >&2' ERR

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
trap - ERR

echo
echo "built $OUT"
echo "run it with: open $OUT"
