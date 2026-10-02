# shellcheck shell=bash
# Source this before running swift commands in this repository.
#
# SWIFTPM_CUSTOM_LIBS_DIR is only needed on a machine whose Command Line Tools ship stale
# Swift 5.10 *.private.swiftinterface files, which makes SwiftPM fail to link its own
# manifest API. Scripts/bootstrap-toolchain.sh builds the patched mirror.
#
# It is exported ONLY when that mirror exists. Pointing it at a missing directory breaks a
# perfectly healthy toolchain, so a machine that never needed the workaround, such as a CI
# runner, gets an untouched environment.
if [ -d "${SWIFTPM_FIX_DIR:-$HOME/.local/swiftpm-fix}/ManifestAPI" ]; then
    export SWIFTPM_CUSTOM_LIBS_DIR="${SWIFTPM_FIX_DIR:-$HOME/.local/swiftpm-fix}"
fi
