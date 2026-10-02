#!/usr/bin/env bash
# Run this once Xcode is installed. It checks what Xcode fixes, tells you whether the active
# developer directory needs switching, and says exactly which workarounds can be deleted.
#
#   ./Scripts/adopt-xcode.sh
#
# Two things are expected to change:
#
#   1. SwiftPM stops needing SWIFTPM_CUSTOM_LIBS_DIR. That workaround exists only because
#      this machine's Command Line Tools ship stale Swift 5.10 interface files.
#   2. @State starts compiling. The Command Line Tools ship no SwiftUIMacros plugin, which
#      is why SayingTypeApp is written in AppKit today.
set -uo pipefail

cd "$(dirname "$0")/.."

say() { printf '\n== %s ==\n' "$1"; }

say "active developer directory"
ACTIVE="$(xcode-select -p)"
echo "  $ACTIVE"

XCODE_APP=""
for candidate in /Applications/Xcode.app "$HOME/Applications/Xcode.app" /Applications/Xcode-beta.app; do
    if [ -d "$candidate" ]; then
        XCODE_APP="$candidate"
        break
    fi
done

if [ -z "$XCODE_APP" ]; then
    echo
    echo "Xcode is not installed yet. Install it from the App Store, then run this again."
    echo "It needs roughly 40 GB once expanded."
    exit 1
fi
echo "  found $XCODE_APP"

if [ "$ACTIVE" != "$XCODE_APP/Contents/Developer" ]; then
    echo
    echo "Xcode is installed but not active. Run this, then start this script again:"
    echo
    echo "    sudo xcode-select -s $XCODE_APP"
    echo
    exit 1
fi

say "does SwiftPM work without the workaround?"
CLEAN_BUILD=no
if env -u SWIFTPM_CUSTOM_LIBS_DIR swift build > /tmp/sayingtype-xcode-build.log 2>&1; then
    echo "  yes. swift build succeeds unaided."
    CLEAN_BUILD=yes
else
    echo "  no. The first error was:"
    grep -m1 "error:" /tmp/sayingtype-xcode-build.log | sed 's/^/    /'
fi

say "does @State compile?"
PROBE_DIR="$(mktemp -d)"
cat > "$PROBE_DIR/probe.swift" <<'SWIFT'
import SwiftUI

struct Probe: View {
    @State private var count = 0
    var body: some View { Text("\(count)") }
}
SWIFT
STATE_OK=no
if swiftc -typecheck "$PROBE_DIR/probe.swift" > /tmp/sayingtype-state.log 2>&1; then
    echo "  yes. SwiftUI's macros are available."
    STATE_OK=yes
else
    echo "  no:"
    grep -m1 "error:" /tmp/sayingtype-state.log | sed 's/^/    /'
fi
rm -rf "$PROBE_DIR"

say "what to do next"
if [ "$CLEAN_BUILD" = yes ]; then
    cat <<'NOTE'
  The SwiftPM workaround can go. Delete these, and the lines that mention them in CLAUDE.md:

      Scripts/bootstrap-toolchain.sh
      Scripts/env.sh
      rm -rf ~/.local/swiftpm-fix

  Then check whether Scripts/test.sh still needs its -plugin-path argument, by running
  `swift test` directly a few times. If the TestingMacros error never returns, simplify it.
NOTE
else
    echo "  Keep the SwiftPM workaround for now."
fi

if [ "$STATE_OK" = yes ]; then
    cat <<'NOTE'

  SwiftUI is unblocked. Move Sources/SayingTypeApp to SwiftUI BEFORE writing the hotkey and
  the recording HUD, so that work is not done twice. Backlog item 34.

  One AppKit behaviour has to survive the move: the recording indicator must never take
  focus, or the insertion point leaves the application the user was typing into. In SwiftUI
  that means hosting the HUD in a non-activating NSPanel rather than a plain window.
NOTE
fi
echo
