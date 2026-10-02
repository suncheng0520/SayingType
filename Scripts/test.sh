#!/usr/bin/env bash
# Runs the test suite.
#
# Why this exists rather than just `swift test`: on this toolchain an incremental
# `swift test` intermittently plans the compile without the Swift Testing macro plugin, and
# then fails with
#
#   error: external macro implementation type 'TestingMacros.TestDeclarationMacro' could not
#   be found for macro 'Test'; plugin for module 'TestingMacros' not found
#
# even though nothing changed. Diffing the compiler invocations shows the failing plan is
# simply missing `-plugin-path .../host/plugins/testing`; a clean build includes it. Passing
# it explicitly makes every run behave like a clean one, with no cache clearing and no
# rebuild.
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
# shellcheck source=env.sh
source Scripts/env.sh

PLUGINS="$(xcode-select -p)/usr/lib/swift/host/plugins/testing"
if [ ! -d "$PLUGINS" ]; then
    echo "warning: no Swift Testing macro plugin at $PLUGINS" >&2
    exec swift test "$@"
fi

exec swift test -Xswiftc -plugin-path -Xswiftc "$PLUGINS" "$@"
