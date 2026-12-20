#!/usr/bin/env bash
# Runs a command that reads a recording as the app, and prints what it printed.
#
#   ./Scripts/as-app.sh bench --models apple-speech,qwen3-asr --details
#   ./Scripts/as-app.sh transcribe --model apple-speech /absolute/path/to/audio.wav
#
# For the system's recogniser, which macOS lets an application use and a bare executable
# not: `sayingtype bench --models apple-speech` is refused, and this is not. The app is
# started a second time with `--command`; that copy shows no menu, listens to no key and
# opens no microphone, runs the one command and ends. Only `bench`, `transcribe` and `live`
# can be run this way, which is on purpose: see `FileCommands`.
#
# Two things differ from running `sayingtype`. The app is started in no directory to speak
# of, so paths must be absolute; the shipped dictionaries and rules are the app's own
# copies. And `open` does not pass on how the command ended, so this always exits 0: read
# what it printed.
#
# The person at the machine must have allowed the app speech recognition already, by
# choosing the built-in engine in its settings once.
set -euo pipefail

cd "$(dirname "$0")/.."

APP="${SAYINGTYPE_APP:-build/SayingType.app}"
if [ ! -d "$APP" ]; then
    echo "error: no app at $APP; build it first with ./Scripts/make-app.sh" >&2
    exit 1
fi

OUT="$(mktemp -t sayingtype-out)"
ERR="$(mktemp -t sayingtype-err)"
trap 'rm -f "$OUT" "$ERR"' EXIT

open -n -W --stdout "$OUT" --stderr "$ERR" "$APP" --args --command "$@"
cat "$ERR" >&2
cat "$OUT"
