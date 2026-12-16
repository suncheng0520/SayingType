# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project

**Name: SayingType.** You say it, it types it. Modules are `SayingTypeCore`,
`SayingTypeCLI`, `SayingTypeApp`; the command is `sayingtype`; the bundle is
`SayingType.app` with the placeholder identifier `dev.sayingtype.SayingType`, which needs
settling before anyone else builds it because TCC grants are keyed to it.

**Interface: SwiftUI, once Xcode is installed.** Decided. Until then `@State` is a compile
error here and `SayingTypeApp` is AppKit. Move it before the hotkey and HUD are written, not
after. Installing Xcode also retires the `SWIFTPM_CUSTOM_LIBS_DIR` workaround.

Open-source, local-first AI dictation for Apple Silicon macOS. Hold a global push-to-talk key, speak, release: audio is transcribed on-device (WhisperKit), corrected deterministically, and inserted at the cursor of the frontmost app. Output is Traditional Chinese (Taiwan). Nothing leaves the machine.

**Core principle: "Don't rewrite me. Understand me."** What the user said is what gets written. The system fixes recognition errors, proper nouns, punctuation and formatting. It never changes meaning, adds content, or restyles the user's voice unless the user opted into Polish mode.

**Fixed priority: Dictionary > Rule Engine > LLM.** Deterministic layers always win over probabilistic ones. A later layer may not undo or alter what an earlier layer decided; if it does, its change is discarded.

**Licensing:** MIT, and every dependency must be MIT or Apache-2.0 compatible. Currently three: argmax-oss-swift 1.1.0 (MIT, Apache-2.0 for its vendored Hugging Face portions), swift-argument-parser 1.8.2 (Apache-2.0), Yams 5.4.0 (MIT). Recorded in `THIRD-PARTY-NOTICES.md`, which reproduces the Apache-2.0 notice as that licence requires. Keep the count low: this is a tool whose promise is that nothing leaves the machine, and the earlier WhisperKit 0.18.0 pin pulled in nine packages including two crypto libraries. Reference projects (Looped Whisper, Sumi, Sussurro, Psst Free, whisper.cpp, WhisperKit) are for studying architecture, UX and feature design only. Never copy or blend their code; write a clean implementation and record what was learned from each in ARCHITECTURE.md.

## Status (2026-09-28)

The text pipeline works and is tested. `sayingtype correct` and `sayingtype transcribe` both
run end to end. The menu-bar app exists as a skeleton. 105 tests in 12 suites pass.

Built and covered by tests:

- `AnnotatedText`, segment-based text carrying provenance, with layer authority enforced by
  `replace` throwing rather than by convention
- `DictionaryResolver`, exact longest-match, idempotent, annotating canonical terms so rules
  see the same structure however the user phrased something
- `ScriptNormalizer`, ICU Simplified to Traditional. It does rewrite some text that is
  already Traditional (沉默 to 沈默, 干擾 to 乾擾; `docs/measurements.md` section 22). Dictionary
  terms are protected from that; ordinary words are not yet, and the fix waits on real
  recordings
- `RuleEngine`, YAML rules with span-aware conditions, profiles default/writing/coding/chat
- `Pipeline`, script then dictionary then rules, with modes raw/correct/polish
- `TranscriptionEngine` and `WhisperKitEngine`, including vocabulary prompt biasing
- `ContextEngine`, choosing which dictionary terms are worth decoder prompt tokens
- `PhoneticMatcher` and `Pinyin`, pronunciation matching behind per-entry opt-in and four
  further guards, producing a suggestion rather than an edit whenever any guard fails
- `SayingType.app`, an AppKit menu-bar app with push-to-talk wired end to end: the
  trigger, `AVAudioEngine` capture resampled to 16 kHz, recognition, the text pipeline, and
  insertion at the cursor with a pasteboard fallback. The default trigger is right Command
  held alone for 0.5 s and released to finish (`ModifierHoldPolicy`, `ModifierHoldMonitor`,
  a listen-only event tap); the Carbon chords remain in the menu as toggles. It builds, runs and stays resident.
  The dictation path has never been exercised against real audio hardware, because Core
  Audio refuses to start for a non-interactive process here

Acceptance case 001 passes from text and end to end from audio. Case 002, whose input is the
literal output of a real recognition run, passes too.

Not built: Polish mode, and a settings interface.

Untested rather than unbuilt: everything that needs a microphone or a focused text field.
`afplay` cannot even play a system sound from this execution context, so the hold-and-speak
path has to be checked by hand. `CODESIGN_IDENTITY="Dictation Dev" ./Scripts/make-app.sh`
then `open build/SayingType.app`, hold right Command until the indicator appears, speak, and
let go.

Phase-1 deliverables: `PRODUCT.md`, `ARCHITECTURE.md`, `ROADMAP.md`, `AGENTS.md`,
`docs/backlog.md`, the repository layout, the app skeleton, the WhisperKit proof of concept,
the dictionary resolver and the first tests are all in place. Filing the backlog as GitHub
issues needs a remote and the user's go-ahead.

`AGENTS.md` holds the rules for any coding agent working here. Read it.

## Dev environment (verified 2026-09-28)

- macOS 27.2, arm64. Swift 6.4 from Command Line Tools at `/Library/Developer/CommandLineTools`.
- **Xcode is not installed**, so `xcodebuild` fails. Everything builds and tests with SwiftPM. Do not add `.xcodeproj` or `.xcworkspace` files.
- **Every `swift` command in this repo needs `SWIFTPM_CUSTOM_LIBS_DIR` set.** This Command Line Tools install ships stale Swift 5.10 `*.private.swiftinterface` files in both `usr/lib/swift/pm/ManifestAPI/` and `usr/lib/swift/pm/PluginAPI/`. The compiler prefers a private interface, so manifests and build plugins compile against the 5.10 API and then fail to link against the 6.4 dylib, with `Undefined symbols: PackageDescription.Package.__allocating_init(...)` or `no such module 'PackagePlugin'`. `Scripts/bootstrap-toolchain.sh` mirrors **only** `ManifestAPI` and `PluginAPI` to `~/.local/swiftpm-fix`, deletes the four stale files, and `Scripts/env.sh` exports the variable. No sudo needed. Do not widen that mirror to the whole `pm/` directory: `SwiftBuild.framework` and its neighbours resolve helper paths relative to their own location, and copying them breaks macro plugin resolution, which surfaces as `plugin for module 'TestingMacros' not found` on every `swift test`. Re-run the bootstrap after any toolchain update. Fixing the system install instead (`sudo rm -rf /Library/Developer/CommandLineTools && xcode-select --install`) would also work and would let the variable go away.
- Verified working with that variable set: `swift build`, `swift test`, Swift Testing, SwiftPM build plugins, and argmax-oss-swift 1.1.0 as a dependency, including real transcription.
- **SwiftUI's `@State` does not compile here.** The Command Line Tools ship `libObservationMacros.dylib`, `libSwiftMacros.dylib` and the testing plugin, but not `SwiftUIMacros`, so `@State`, `#Preview` and `@Entry` are hard errors. `@Observable` works. This constrains the app layer and needs a decision before M3; `docs/measurements.md` lays out the three options.
- Sign local dev builds with a stable self-signed certificate, not ad-hoc (`-`). Accessibility and Microphone grants are keyed to the signing identity and are silently lost on every rebuild when ad-hoc signed.
- `swift-format` ships inside the Command Line Tools, so linting needs no dependency. `./Scripts/lint.sh` checks, `--fix` rewrites. `Package.swift` is excluded on purpose: the formatter hoists the import above the tools-version comment, which SwiftPM requires to be the first line.
- Installed: Homebrew, `git`, `gh` (authenticated, for the issue backlog), `ollama` (future Polish mode). Not installed: Xcode, xcodegen, tuist, swiftlint, opencc.
- The directory name contains spaces, so `Package.swift` must set `name:` explicitly and every shell command must quote paths.

## Commands (target layout; confirm names when the package lands)

```bash
source Scripts/env.sh                             # required once per shell, before any swift command
swift build                                       # all targets
./Scripts/test.sh                                 # all tests, use this instead of `swift test`
./Scripts/test.sh --filter DictionaryResolutionTests   # one suite, by its Swift type name
./Scripts/test.sh --filter idempotent                   # one test, by its function name
./Scripts/bootstrap-toolchain.sh                  # rebuild the patched SwiftPM mirror
./Scripts/make-fixture-audio.sh                   # regenerate the synthesised audio fixtures
swift run sayingtype correct --profile writing "raw text"   # text pipeline, no audio
swift run sayingtype transcribe path/to/audio.wav           # full pipeline from a file
swift run sayingtype import-vocabulary --terms a.yaml --corrections b.yaml   # personal dictionary
swift run sayingtype bench-record                           # record yourself reading sentences
swift run sayingtype bench --details                        # compare engines on those recordings
```

Use `./Scripts/test.sh`, not `swift test` directly. An incremental `swift test` on this
toolchain intermittently plans the compile without the Swift Testing macro plugin and fails
with `plugin for module 'TestingMacros' not found`, even when nothing changed. Diffing the
compiler invocations shows the failing plan is missing `-plugin-path`, which a clean build
includes, so the script passes it explicitly and every run then behaves like a clean one.

That error is also a frequent red herring in the other direction. A genuine compile error in
one run can make the next incremental run report this instead of the real problem, so if it
appears while running `swift test` by hand, look for an ordinary error first.

Use Swift Testing (`import Testing`, `@Test`) for new tests. Acceptance cases are data files under `Tests/Fixtures/` (input, expected output, profile, dictionaries), so the CLI, the tests and other agents share the same cases.

## Layout

```
Package.swift                 # name is set explicitly; the directory name has spaces
Sources/
  SayingTypeCore/              # pure Swift: no AppKit, AVFoundation or WhisperKit
    Text/                     # AnnotatedText, Layer, Edit, ScriptNormalizer
    Dictionary/               # TermDictionary, DictionaryLoader, DictionaryResolver
    Rules/                    # Rule, RuleLoader, RuleEngine
    Pipeline/                 # Pipeline, TranscriptionEngine, ContextEngine
  WhisperKitEngine/           # the only target that may import WhisperKit
  SayingTypeCLI/               # `sayingtype correct` and `sayingtype transcribe`
  SayingTypeApp/               # AppKit menu-bar app
Tests/
  SayingTypeCoreTests/
  Fixtures/acceptance/        # acceptance cases as YAML data, not inline strings
  Fixtures/audio/             # generated by Scripts/make-fixture-audio.sh, git-ignored
Scripts/                      # bootstrap-toolchain, env, test, lint, make-app,
                              #   make-signing-cert, make-fixture-audio
dictionary/                   # global, books, people, ai, programming, projects/
rules/                        # default, writing, coding, chat
docs/                         # measurements.md (the evidence base), backlog.md
```

Hard rule: everything between ASR output and cursor insertion lives in `SayingTypeCore` and
runs under `./Scripts/test.sh` with no audio, no GUI, no permissions and no network. The app
and the CLI are thin shells around it.

**Personal data never goes in this repository, which is public.** One person's own
dictionary lives in `~/Library/Application Support/SayingType/dictionary/` and their bench
recordings in `.../SayingType/bench/` (`UserLocations`). The personal dictionary is merged
after the shipped ones, so it wins; the app and the CLI pass it in, and tests never do. Do
not copy terms, names or corrections from those files into code, tests, fixtures or docs:
invent neutral examples instead.

`dictionary/` and `rules/` stay at the repository root as user-facing configuration rather
than becoming SwiftPM resources, because SwiftPM resources must live inside a target
directory. Tests find them from `#filePath`, and `Scripts/make-app.sh` copies them into the
bundle's Resources.

## Architecture

### Pipeline (order is fixed)

Microphone → Audio/VAD → Context Engine → ASR → Dictionary Resolver → Rule Engine → Optional LLM → Cursor Output

- **Context Engine** runs before ASR. It decides the active profile and dictionaries (from the frontmost app; later per project) and can feed vocabulary hints to the engine as a Whisper prompt. Per-App Vocabulary, Per-Project Vocabulary and context-aware dictionary retrieval plug in here later. Keep the seam, do not build them in the MVP.
- **ASR** sits behind a `TranscriptionEngine` protocol. v1 is `WhisperKitEngine`. Planned: `WhisperCppEngine`, `Qwen3ASREngine`, `CloudEngine`. Nothing outside the engine module may import WhisperKit.
- **Script normalization** (Simplified → Traditional, Taiwan variant) is a mandatory step right after ASR. Whisper models often emit Simplified Chinese for Mandarin regardless of the speaker, and dictionaries and rules are written in Traditional only. opencc is not installed; the converter implementation is an open decision for ARCHITECTURE.md.
- The intermediate representation is **annotated text, not a plain String**. Spans carry their source (asr, dictionary, rule, llm), category and confidence. Rules need dictionary spans (see acceptance test 1), the UI needs to show what changed, and the LLM guard needs protected spans.

### Modes and profiles

Two independent axes. Mode is how much transformation; profile is which rule set and dictionaries.

| Mode | Layers | Determinism |
|------|--------|-------------|
| Raw | ASR + script normalization only | offline, reproducible |
| Correct | + Dictionary Resolver + Rule Engine | offline, reproducible, **never calls an LLM** |
| Polish | Correct + local LLM (Ollama) | probabilistic, guarded |

Profiles: `rules/default.yaml` always applies; `writing`, `coding` and `chat` layer on top. Correct mode is the product. It must be right before Polish gets any attention.

### Dictionary

One file per category, category name = top-level key:

```yaml
books:
  - canonical: "《奧德賽》"
    aliases: ["奧德賽", "奧德塞"]
people:
  - canonical: "卡繆"
    aliases: ["卡謬"]
ai:
  - canonical: "WhisperKit"
    aliases: ["Whisper Kit"]
```

Resolver semantics:

- Load order: `global.yaml` → topic files → `projects/*`; later entries win on conflict. Extend the schema only additively.
- Longest match first, left to right, non-overlapping. Matching the canonical form itself is a no-op, so **the resolver must be idempotent**: `resolve(resolve(x)) == resolve(x)`, and `《奧德賽》` must never become `《《奧德賽》》`. Test this explicitly.
- Match tiers in priority order: exact alias → pronunciation match → fuzzy. Chinese ASR errors are homophones (奧德塞/奧德賽, 卡謬/卡繆, 歐拉馬/奧拉馬), so "fuzzy" means phonetic similarity (pinyin or zhuyin, tone-insensitive first), not character edit distance. English aliases match case- and whitespace-insensitively. Fuzzy matches need a minimum length and a threshold; never fuzzy-match a single character.
- A canonical form may add punctuation (《》 for titles, 「」 for concepts). Such entries are context-sensitive (「荒謬」 as Camus's concept vs. 很荒謬 as an adjective), so scope them to project dictionaries rather than global ones.
- Every substitution is logged with its tier so the app can show it and the user can undo it.

### Rule Engine

Rules are YAML data in `rules/`, applied in file order, deterministic, and unit-tested as before/after pairs. Expected rule kinds: punctuation normalization (full-width in Chinese text, half-width in code), CJK/Latin spacing, optional filler removal (嗯, 那個, 就是, only when they are fillers), number formatting, and conjunction normalization with structural context. Rules may read dictionary spans and their categories. Rules may not modify text inside a dictionary span.

### LLM (Polish mode only)

Local via Ollama. The prompt forbids adding, removing or reordering content. Dictionary spans are protected: after the LLM returns, verify that every canonical term is still present verbatim and that the length stays within a bounded ratio of the input. On any violation, discard the LLM output and return the Correct-mode result.

### Cursor output and platform constraints

- Insertion order: Accessibility API on the focused element, then fall back to pasteboard + ⌘V with the previous pasteboard contents restored. Synthesized keystrokes cannot type CJK reliably.
- The app must be **non-sandboxed**: controlling other apps through Accessibility and posting synthesized input do not work under App Sandbox. Distribution is direct download or Homebrew cask, notarized, not the Mac App Store.
- Permissions: Microphone, Accessibility (insertion and key monitoring), possibly Input Monitoring. Detect missing grants and explain them in the UI; never fail silently.
- Push-to-talk needs both key-down and key-up. Carbon `RegisterEventHotKey` delivers both for modifier+key combos without any permission. Modifier-only keys need a CGEvent tap plus Accessibility; right Command is done this way, listen-only, and gets no keyboard events while Secure Input is on.

## Acceptance test 1 (Correct mode, writing profile)

Input (ASR text):

```
我昨天讀奧德賽跟鼠疫，我覺得卡繆對荒謬的處理跟異鄉人有點不同。
```

Expected output:

```
我昨天讀《奧德賽》和《鼠疫》，我覺得卡繆對「荒謬」的處理跟《異鄉人》有點不同。
```

Nothing else may change: no author names, no background on the works, no rewording of the user's opinion. What the test exercises, and the traps:

1. Three title substitutions from the `books` dictionary. 卡繆 is already canonical and stays untouched.
2. 荒謬 → 「荒謬」 needs an entry that is **not** in the example dictionary (for example a `concepts` category in a project dictionary). The test fixture must ship it.
3. Only the first 跟 becomes 和. A global 跟→和 replacement fails the test because the second 跟 (跟《異鄉人》有點不同) must stay. The rule is structural: normalize 跟 to 和 only when it joins two book titles, meaning two dictionary spans whose category is `books`. It was "any shared category" until a personal dictionary of several hundred terms made it fire between any two places, people or tools. This is why rules see spans, not strings.
4. Existing punctuation (，。) is preserved, not regenerated.
5. Running the pipeline on its own output must be a no-op (idempotence).

## Development principles

- Reliable dictation first, agents later. No RAG, meeting transcription, multi-model routing (Qwen3-ASR and friends) or a full Prompter in early milestones. Keep the seams (engine protocol, Context Engine, dictionary layers) so they can be added.
- Every milestone must run and be testable end-to-end on this machine. A milestone that only compiles is not done.
- A change that makes the system "improve" the user's wording is wrong by definition unless it lives inside Polish mode.
- Future scope to design for but not build now: Per-App Vocabulary, Per-Project Vocabulary, context-aware dictionary retrieval, Ollama polish, Qwen3-ASR, meeting transcription, conversation context, real-time prompter.
