#!/usr/bin/env bash
# Formats and lints with swift-format, which ships with the Swift toolchain, in Xcode and in
# the Command Line Tools alike, so there is no dependency to add and nothing to install.
#
# Package.swift is excluded from formatting on purpose: swift-format hoists `import
# PackageDescription` above the `// swift-tools-version:` comment, and SwiftPM requires that
# comment to be the first line, so formatting the manifest breaks the build.
#
#   ./Scripts/lint.sh          # check only, non-zero exit on a finding
#   ./Scripts/lint.sh --fix    # rewrite files in place
set -euo pipefail

cd "$(dirname "$0")/.."

# Asks `swift format` itself rather than looking for the binary, because where it lives
# differs: the Command Line Tools put it in usr/bin, Xcode (as on the CI runner) inside
# Toolchains/XcodeDefault.xctoolchain, where the old path check could not see it.
if ! swift format --version >/dev/null 2>&1; then
    echo "swift-format not found in the active toolchain" >&2
    exit 1
fi

if [ "${1:-}" = "--fix" ]; then
    swift format --in-place --recursive Sources Tests iOS/App iOS/Keyboard iOS/Shared
    echo "formatted Sources, Tests and the phone app"
else
    swift format lint --strict --recursive Sources Tests iOS/App iOS/Keyboard iOS/Shared
fi
