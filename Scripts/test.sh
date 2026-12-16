#!/usr/bin/env bash
# Runs the test suite. This is what CI runs.
#
# Under Xcode it is plain `swift test`. The wrapper is here for what happens with the Command
# Line Tools alone, where an incremental `swift test` intermittently plans the compile
# without the Swift Testing macro plugin and then fails with
#
#   error: external macro implementation type 'TestingMacros.TestDeclarationMacro' could not
#   be found for macro 'Test'; plugin for module 'TestingMacros' not found
#
# even though nothing changed. Diffing the compiler invocations showed the failing plan was
# simply missing `-plugin-path .../host/plugins/testing`; a clean build includes it. So when
# that directory sits beside the active developer directory, which is the Command Line Tools
# layout, it is passed explicitly and every run behaves like a clean one. Xcode keeps the
# plugin inside its own toolchain and finds it unaided: four incremental runs on Xcode 27.3,
# with and without changes, never produced the error.
#
# Note that this error is also a red herring in a second way: a genuine compile error in one
# run can make the next incremental run report this instead of the real problem. With the
# flag passed, a macro error that still appears is a real one.
#
#   ./Scripts/test.sh                          # everything
#   ./Scripts/test.sh --filter DictionaryResolutionTests   # one suite, by Swift type name
#   ./Scripts/test.sh --filter idempotent                   # one test, by function name
set -euo pipefail

cd "$(dirname "$0")/.."

PLUGINS="$(xcode-select -p)/usr/lib/swift/host/plugins/testing"
if [ -d "$PLUGINS" ]; then
    exec swift test -Xswiftc -plugin-path -Xswiftc "$PLUGINS" "$@"
fi

exec swift test "$@"
