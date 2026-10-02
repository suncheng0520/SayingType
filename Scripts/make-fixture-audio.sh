#!/usr/bin/env bash
# Regenerates the audio fixtures under Tests/Fixtures/audio from the `input` field of each
# acceptance case that declares `requires: [asr]`. Audio is synthesised rather than recorded
# so the repo stays small and the cases stay reproducible on any Mac.
#
# WhisperKit expects 16 kHz mono PCM.
set -euo pipefail

cd "$(dirname "$0")/.."
VOICE="${DICTATION_FIXTURE_VOICE:-Meijia}"
OUT="Tests/Fixtures/audio"
mkdir -p "$OUT"

# Some installed Mandarin voices are listed but not rendered, and emit a 0.01 s file in
# silence. Fail loudly instead of shipping an empty fixture.
MIN_BYTES=20000

synth() {
    local name="$1" text="$2"
    local aiff="$OUT/$name.aiff" wav="$OUT/$name.wav"
    say -v "$VOICE" -o "$aiff" "$text"
    afconvert -f WAVE -d LEI16@16000 -c 1 "$aiff" "$wav"
    rm -f "$aiff"
    local size
    size=$(stat -f%z "$wav")
    if [ "$size" -lt "$MIN_BYTES" ]; then
        echo "error: $wav is only ${size} bytes; voice '$VOICE' did not render." >&2
        echo "       pick another with: say -v '?' | grep zh_TW" >&2
        exit 1
    fi
    printf '  %-28s %7s bytes\n' "$name.wav" "$size"
}

echo "synthesising fixtures with voice '$VOICE'"
synth "acceptance-001" "我昨天讀奧德賽跟鼠疫，我覺得卡繆對荒謬的處理跟異鄉人有點不同。"
synth "tech-vocabulary" "我在用 Ollama 跑本地模型，也試過 WhisperKit 跟 ComfyUI。"
echo "done"
