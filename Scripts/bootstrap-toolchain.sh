#!/usr/bin/env bash
# Works around a broken Command Line Tools install where SwiftPM's manifest and plugin
# APIs ship stale Swift 5.10 *.private.swiftinterface files. The compiler prefers a
# private interface, so Package.swift manifests and build plugins compile against the
# 5.10 API and then fail to link against the current 6.x libPackageDescription.dylib
# ("Undefined symbols: PackageDescription.Package.__allocating_init(...)" and
# "no such module 'PackagePlugin'").
#
# This builds a patched, user-writable copy of just the two directories that
# SWIFTPM_CUSTOM_LIBS_DIR governs, with the stale files removed. No sudo required.
#
# Only ManifestAPI and PluginAPI are mirrored. Do NOT mirror the rest of
# usr/lib/swift/pm: SwiftBuild.framework and friends resolve helper paths relative to
# their own location, and copying them breaks macro plugin resolution, which shows up
# as "plugin for module 'TestingMacros' not found" when running swift test.
#
#   ./Scripts/bootstrap-toolchain.sh      # build the mirror
#   source Scripts/env.sh                 # export the variable into your shell
#
# Re-run after any Command Line Tools or Xcode update. Repairing the system install
# instead (sudo rm -rf /Library/Developer/CommandLineTools && xcode-select --install)
# removes the need for this entirely.
set -euo pipefail

SRC="$(xcode-select -p)/usr/lib/swift/pm"
DST="${SWIFTPM_FIX_DIR:-$HOME/.local/swiftpm-fix}"

[ -d "$SRC" ] || { echo "error: no SwiftPM library directory at $SRC" >&2; exit 1; }

echo "mirroring ManifestAPI and PluginAPI from $SRC -> $DST"
rm -rf "$DST"
mkdir -p "$DST"
for d in ManifestAPI PluginAPI; do
    [ -d "$SRC/$d" ] || { echo "error: $SRC/$d is missing" >&2; exit 1; }
    cp -R "$SRC/$d" "$DST/$d"
done
chmod -R u+w "$DST"

removed=$(find "$DST" -name '*.private.swiftinterface' -print -delete | wc -l | tr -d ' ')
echo "removed $removed stale private swiftinterface file(s)"
echo
echo "now run:  source Scripts/env.sh"
