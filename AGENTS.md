# AGENTS.md

Rules for any coding agent or contributor working in this repository. `CLAUDE.md` holds the
environment and architecture briefing. This file holds the rules you are not allowed to
break, and the reasoning behind each one so you can apply it to cases it does not name.

## 1. The product invariant

The user said something. The system writes what they said.

Every change is measured against that. The pipeline may fix a recognition error, restore a
proper noun, normalise punctuation, and convert script. It may not improve the user's
phrasing, add information they did not supply, reorder their argument, or make their
sentence more fluent. If a change makes the output "better writing" than the input, that
change is a bug unless the user explicitly asked for Polish mode.

This is easy to violate by accident. A rule that rewrites 跟 to 和 everywhere reads like
punctuation tidying and is actually an opinion about the user's prose. The test suite exists
mostly to catch this class of mistake.

## 2. Layer priority is fixed

Dictionary, then Rule Engine, then LLM. A later layer may not undo or alter what an earlier
layer decided. If an LLM edit touches a span the dictionary produced, the edit is discarded
and the earlier result stands.

The reason is auditability. A deterministic layer can be explained to the user, reverted
precisely, and unit-tested. A probabilistic one cannot. So the deterministic layers get
authority, and the probabilistic one gets whatever is left.

## 3. What each mode is allowed to do

| Mode | May change | Must never |
|---|---|---|
| Raw | script normalisation only | anything else |
| Correct | dictionary substitutions, rules, punctuation, script | call an LLM, reword, add content |
| Polish | everything Correct does, plus LLM cleanup | drop or contradict the user's content |

Correct mode is the product. It must never make a network call, never load a language
model, and must produce identical output for identical input on any machine. If you find
yourself wanting to put a model into Correct mode to solve a problem, the problem is
specified wrong.

## 4. Silent edits versus suggestions

An exact dictionary alias hit is applied silently. Anything less certain is surfaced as a
suggestion the user can accept, and is not written into their text.

This is not conservatism for its own sake. Measured on this project's own fixtures, phonetic
similarity does not separate the cases we must fix from the cases we must leave alone:
`鼠疫` against `數億` scores higher than `卡繆` against `卡謬`. No threshold fixes that,
because Mandarin is dense in homophones. So certainty has to come from somewhere other than
the sound, and where it cannot, the user decides rather than the machine.

Before you loosen a matching rule, add the case that motivated it to the fixtures, and check
what it does to the existing cases.

## 5. Testing

- `SayingTypeCore` must be testable with no audio, no GUI, no permissions and no network.
  Anything that breaks that belongs in another target.
- Acceptance cases live in `Tests/Fixtures/acceptance/` as YAML data, never as inline
  strings in a test file, so the CLI and other tools can run the same cases.
- Every case is additionally checked for two invariants: running the pipeline on its own
  output changes nothing, and the output introduces no content absent from the input.
- A case that a capability cannot satisfy yet declares `requires:` and is skipped, not
  deleted and not marked expected-to-fail.
- Run the suite with `./Scripts/test.sh`, never bare `swift test`, and a single suite or
  test with `./Scripts/test.sh --filter <Swift type or function name>`. `CLAUDE.md` explains
  why the wrapper is needed.

New matching or rule behaviour arrives with a fixture that fails before the change and
passes after. A fixture that only passes is not evidence.

## 6. Toolchain

Xcode 27 is the active developer directory and `swift build` needs no setup. Run tests with
`./Scripts/test.sh` and lint with `./Scripts/lint.sh`, which is what CI runs. `CLAUDE.md`
records the Command Line Tools workaround this replaced, in case its error ever comes back.

Do not add an Xcode project. Xcode is installed now, and the build still stays SwiftPM-only.

## 7. Module boundaries

- `SayingTypeCore` imports Foundation and Yams. Not AppKit, not AVFoundation, not WhisperKit.
- `WhisperKitEngine` is the only target permitted to import WhisperKit, and
  `Qwen3ASREngine` the only one permitted to import MLX, with its own tests, which need
  it to rehearse a failure of MLX's. Everything else talks to the `TranscriptionEngine`
  protocol.
- Platform code that needs Accessibility, audio capture or the pasteboard lives in the app
  target, behind a protocol the core can fake in tests.

If you need to break one of these to make something work, that is a design signal. Raise it
rather than routing around it.

## 8. Reference projects

Looped Whisper, Sumi, Sussurro, Psst Free, whisper.cpp and WhisperKit are studied for
architecture, UX and feature design. Their code is not copied into this repository, and code
from different projects is never blended. Read them, understand the decisions, write a clean
implementation, and record what was learned in `ARCHITECTURE.md`. The same goes for
mlx-audio, whose Python was the reference the Qwen3-ASR engine was checked against.

Every dependency must be MIT or Apache-2.0 compatible. Check the license before adding one,
and record it.

## 9. Data files

Dictionaries and rules are user-editable data at the repository root, not resources inside a
SwiftPM target. Tests locate them from `#filePath`; the app bundle gets them from
`Scripts/make-app.sh`. Adding a field to either schema must keep existing files valid.

Aliases that came from a real ASR run are marked `# observed`. Do not silently mix guessed
aliases in with measured ones.

## 10. What you do not decide alone

Ask rather than assume when a change would:

- alter what Correct mode is permitted to change
- make a fuzzy match apply silently instead of suggesting
- send any user text off the machine
- add a dependency, especially one whose license is not MIT or Apache-2.0
- create anything outside this repository, such as a public repo, issues or a release

Everything else, make the call and write down why.
