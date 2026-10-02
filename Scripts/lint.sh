#!/usr/bin/env bash
# Formats and lints with swift-format, which ships inside the Command Line Tools, so there
# is no dependency to add and nothing to install.
#
# Package.swift is excluded from formatting on purpose: swift-format hoists `import
# PackageDescription` above the `// swift-tools-version:` comment, and SwiftPM requires that
# comment to be the first line, so formatting the manifest breaks the build.
#
#   ./Scripts/lint.sh          # check only, non-zero exit on a finding
#   ./Scripts/lint.sh --fix    # rewrite files in place
set -euo pipefail

cd "$(dirname "$0")/.."

if ! command -v swift-format >/dev/null 2>&1 && [ ! -x "$(xcode-select -p)/usr/bin/swift-format" ]; then
    echo "swift-format not found in the active toolchain" >&2
    exit 1
fi

if [ "${1:-}" = "--fix" ]; then
    swift format --in-place --recursive Sources Tests
    echo "formatted Sources and Tests"
else
    swift format lint --strict --recursive Sources Tests
fi
