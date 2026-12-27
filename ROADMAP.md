# SayingType roadmap

This file is the milestone view: what each milestone proves, how you know it is finished,
and why it comes where it does. The numbered work items live in
[`docs/backlog.md`](docs/backlog.md) and are not repeated here. The numbers quoted below
come from [`docs/measurements.md`](docs/measurements.md), which records what was measured on
this machine rather than what was assumed.

## The governing rule

Every milestone has to run and be testable on a real machine before the next one starts. A
milestone whose only output is code that compiles is not done.

Each milestone therefore ends with a command a person can type and watch work. This project
spans audio capture, a machine learning model, and writing text into another application's
window. Almost all of the risk sits in the joins between those, not inside any one of them.
A green unit suite with nothing running end to end would hide exactly those failures.

## M0, toolchain and skeleton. Complete.

Proved that the project can be built at all on this machine.

Xcode was not installed then, and the Command Line Tools shipped stale Swift 5.10 interface
files that broke SwiftPM. `Scripts/bootstrap-toolchain.sh` and `Scripts/env.sh` worked around
that without sudo by mirroring only `ManifestAPI` and `PluginAPI`. The mirror had to stay
that narrow: copying the whole `pm` directory broke the Swift Testing macro plugin, and the
build still succeeded in that state, so the damage showed up only in the test run. Both
scripts were deleted on 2026-12-16, when Xcode 27.3 was installed and `swift build` worked
unaided.

Exit criterion, met: `swift build`, `./Scripts/test.sh` and `swift run sayingtype` all work,
and WhisperKit, from `argmax-oss-swift` pinned at exactly 1.1.0, builds, links and
transcribes.

## M1, Correct mode, text only. Mostly complete.

Proves the product idea with none of the platform risk attached. No audio, no window server,
no permissions. Everything runs under `./Scripts/test.sh`.

Built and passing:

- `AnnotatedText`, segments carrying provenance rather than a string plus offsets, so an
  edit cannot invalidate another span's position.
- `Layer.authority`, which encodes Dictionary > Rule Engine > LLM as data rather than as a
  convention, so a later layer cannot quietly overwrite an earlier one.
- `DictionaryLoader` and `DictionaryResolver`: exact longest match, left to right,
  non-overlapping, idempotent. `《奧德賽》` never becomes `《《奧德賽》》`.
- `ScriptNormalizer` over the ICU `Simplified-Traditional` transform, with a test asserting
  that already-Traditional text comes back unchanged across 后/後, 干/乾/幹, 发/髮/發,
  里/裡 and 面/麵. That test was eleven words and was not enough: ICU rewrote 123 of 714.
  Since 2026-12-19 the text is asked which script it is in, and Traditional text is left
  alone; and Simplified text has OpenCC's phrase table laid over ICU, as data.
- `RuleEngine` with span-aware conditions, and the `default`, `writing`, `coding` and `chat`
  profiles.
- A fixture-driven acceptance runner over `Tests/Fixtures/acceptance/*.yaml`, checking the
  expected text, the forbidden substrings, idempotence, and that the input is recoverable.
- `sayingtype correct`, with `--explain` printing every change and the layer responsible.

Exit criterion, met: acceptance case 001 passes. The full suite is 105 tests in 12 suites.

What remains. There is no Chinese-to-Latin spacing rule yet, which is the one formatting gap
left in the measured biased output. Filler handling and number formatting are named in
`CLAUDE.md` as expected rule kinds and are not written. (Since then: the spacing rule on
2026-12-19, and of fillers one rule, for a clause that is only a hesitation sound, off
until asked for; `docs/measurements.md` sections 35 and 40.) The suggestion channel is now wired
end to end in the data model, `Certainty.suggested` and `AnnotatedText.suggestions`, and
pronunciation matching produces suggestions whenever a candidate fails one of its guards.
What is missing is somewhere for a person to see them, which is M4.

## M2, recognition. Partly done.

Proves that speech reaches corrected text with no interface in the way.

Working today: the `TranscriptionEngine` protocol, the `WhisperKitEngine` actor, which is
the only target that imports WhisperKit, vocabulary biasing through `promptTokens`, the
`ContextEngine` that chooses which dictionary terms are worth the prompt budget, and
`sayingtype transcribe` end to end from a file.

Biasing is a feature, not a tuning knob. A 146 MB model with the user's vocabulary in the
decoder prompt beat a 627 MB model without it. A full run on the acceptance audio recognised
every proper noun intact, loaded the model in 22.5 seconds cold, and recognised 6.6 seconds
of audio in 1.07 seconds with 19 terms biased.

Remaining: model management, meaning download progress, cache location and a first run that
does not look like a hang while Core ML specialises the model. And the default model
decision, below.

Acceptance case 002 now passes. Its errors, 奧的賽, 數義 and 卡妙, are recorded as exact
aliases marked `# observed`, which is the intended treatment for a mistake that has actually
been seen. Pronunciation matching is for the ones nobody has written down.

## M3, the macOS app. Skeleton only.

This is the largest remaining piece and the one that decides whether the MVP exists. What
exists is a `SayingTypeApp` target holding an AppKit menu-bar shell: a status item, mode and
profile submenus, and a Correct Clipboard command that runs the text pipeline over the
pasteboard. None of the dictation path is built, and there is no `Scripts/make-app.sh` yet,
although `CLAUDE.md` refers to one.

It proves the parts the core suite structurally cannot: a push-to-talk key that delivers
both key edges, audio capture into the async pipeline, permission grants that are explained
rather than silently missing, and insertion at the cursor of another process.

Constraints already known, so nobody rediscovers them. The app must be non-sandboxed,
because Accessibility control of other apps does not work under App Sandbox. Local builds
need a stable self-signed identity, because Accessibility and Microphone grants are keyed to
the signing identity and ad-hoc signing loses them on every rebuild. Carbon
`RegisterEventHotKey` gives both key edges for modifier-plus-key combinations with no
permission; modifier-only keys need a CGEvent tap and Accessibility. The recording indicator
must not take focus, because stealing focus breaks insertion into the app the user was
typing in.

Exit criterion: hold the key, speak, release, and corrected Traditional Chinese appears at
the cursor in Cursor. Cursor is named on purpose. It is Electron, which is the least
cooperative insertion target, and it is the editor this is being built to be used in.

## M4, modes, profiles, and showing what changed

Proves that the user stays in control of edits the system made.

Mode and profile selection, per-app profile defaults, a view of what changed with the
ability to revert one edit without undoing the rest, accepting or rejecting suggestions, and
dictionary editing in the app. `Edit` already carries the layer, category, rule id and
certainty for exactly this, so most of this milestone is surface, not new machinery.

It comes after M3 because it has nowhere to appear before then. Accepting suggestions
matters more than it sounds: an uncertain match is never written into the text, so without
this surface those matches are simply discarded.

Exit criterion: a user can see every change, revert one of them, and accept a suggestion
that was never written into their text.

Done so far (2026-12-19): the history window lists every sentence of the session with
each change the dictionary and the rules made to it, shows the suggestions that were
held back with a button that takes one as a rule for the future, and lets a word be
taught, which is the first dictionary editing in the app. Not done: taking one edit back
in a sentence already typed elsewhere, refusing a suggestion for good, removing a taught
word from the app, per-app profiles. `docs/measurements.md` section 38. What a rule
removes is now recorded and shown there too, which the hesitation rule needed; section 40.

## M5, Polish mode

The only mode allowed to use a language model, local through Ollama, and opt-in.

The guard is the point. The prompt forbids adding, removing or reordering content, and after
the model returns, every dictionary span must still be present verbatim and the length must
stay within a bounded ratio. Any violation discards the model output and returns the
Correct-mode result. `Pipeline.run` already marks where this stage goes.

Exit criterion: a test that feeds a deliberately misbehaving model and shows the
Correct-mode result surviving unchanged.

It is last because Correct mode is the product, and a model that can rewrite the user is the
fastest way to violate the product invariant by accident.

## Deliberately deferred, and the seam each one will use

Each of these has a place to attach, kept because seams are cheap now and expensive to
retrofit. None is built until dictation itself is reliable.

- Per-app and per-project vocabulary: `ContextEngine.makeContext(profile:appBundleID:)`.
  `RecognitionContext.appBundleID` already exists and is unused.
- Context-aware dictionary retrieval: the same selection function in `ContextEngine`, which
  today just takes the highest-precedence entries that fit the budget.
- whisper.cpp and cloud engines: the `TranscriptionEngine` protocol. Qwen3-ASR came in
  through it on 2026-12-16 without anything upstream changing.
- Meeting transcription and realtime: WhisperKit already ships `EnergyVAD`,
  `VADAudioChunker` and `AudioStreamTranscriber`, and the engine protocol takes raw samples
  as well as a file.
- Prompter, agents, retrieval: nothing, on purpose.
- An iPhone app, asked for on 2026-12-18 as a later goal and begun on 2026-12-25 on the
  `ios` branch, in `iOS/`, when the user had said its shape: an app that is the place of
  control and a keyboard inside it. `SayingTypeCore`, which has no AppKit in it, carried
  over unchanged, and so did the built-in engine. What does not carry over is insertion
  at another app's cursor, which iOS allows only to a keyboard extension, and a keyboard
  extension is given far less memory than either model needs and, by Apple's
  documentation, no microphone. The first build found out, on the user's phone, that the
  keyboard may not listen, that Mandarin is recognised on the device, and that a free
  account lets the two share a folder. The keyboard's shape was then tried three ways
  and built on 2026-12-26: the app stands by behind a picture-in-picture window, and
  the keyboard's key asks it for a sentence. **That is built, and was used as built
  that night**: by the user's account the sentence was typed, and again with the
  window pushed off the edge of the screen, and a sentence left without a stop was
  ended and kept in the app. Then one's own dictionary on the phone, which the user put
  first on 2026-12-27: the Mac's files were copied into the app over the cable that day,
  and teaching the app a word from a sentence was built and put on the phone, where the
  user taught it a word the same day. After it, a better engine than the system's, if
  there is one. That was read and measured on the Mac on 2026-12-26: not Qwen3-ASR as
  the Mac runs it, which needs the graphics processor, refused to an app that is off the
  screen, and Whisper only if a trial on the phone says so, which the user has put after
  the dictionary and which is still to be asked for step by step. Where the settings a
  person needs come in that order has not been said. The icon is the user's logo, since
  2026-12-27. The bundle identifier, how it is distributed and the words about Full
  Access are the user's and not decided. `docs/measurements.md` sections 51, 52, 54, 56,
  57 and 59.

## Open decisions that need a human

Each has a recommended default, so that nothing is blocked while it waits.

**Interface toolkit. Settled: SwiftUI, with the indicator in an AppKit panel.**
`SwiftUIMacros` is not among the macro plugins the Command Line Tools ship, so while they
were the only toolchain here `@State`, `#Preview` and `@Entry` were hard compile errors,
verified with a three-line file and `swiftc`. Section 15 of the measurements has the options
that were weighed then. The menu bar item and the HUD were built in AppKit, since the HUD
must not take focus anyway. Xcode removed the constraint on 2026-12-16.

**Settled: the product is called SayingType, and the interface will be SwiftUI.** The
module, command and bundle names already reflect the first decision. The second became
actionable on 2026-12-16, when Xcode 27.3 was installed: `@State` compiles, and the
`SWIFTPM_CUSTOM_LIBS_DIR` workaround was deleted because Xcode ships an intact SwiftPM. The
trigger was written first, in platform code that does not depend on the interface
framework. The indicator, the result panel and a settings window followed in SwiftUI on
2026-12-18, in `SayingTypeInterface`. The menu, and the windows those sit in, stay AppKit.

One thing still needs a human: the bundle identifier is `dev.sayingtype.SayingType`, which
is a placeholder. Settle it before the first build anyone else runs, because macOS keys
Accessibility and Microphone grants to it and changing it later silently resets them.

**The default model.** Settled on 2026-12-16 by measurement on a real voice: OpenAI's
large-v3-turbo, unquantised, 1.5 GB, which made about 40% fewer character errors than
`openai_whisper-small` for a quarter of a second more per sentence. The human question that
remains is the download: 1.5 GB with no progress shown, inside a load that gives up after
five minutes. Download progress is now the thing to build. `docs/measurements.md` section 24.

**Qwen3-ASR as a second engine. Settled: built.** The dependency on MLX for Swift was
approved on 2026-12-16 and the engine was written the same day. It matches the default
Whisper's accuracy on the 25 recordings and answers in 0.23 s where Whisper takes 0.87 s.
What remained for a human was which engine should be the default: the evidence is one
voice, and the first run downloads 2.5 GB with nothing on screen. The recommendation was
to leave Whisper until download progress exists and a second person has tried both.

**Settled on 2026-12-19 by the person using it: Qwen3-ASR is the default.** It is what
they dictate with, and that day's measurement added a reason that is not speed:
Whisper loses commas, and sometimes the end of what was said, when the speaker pauses, and
Qwen3-ASR does not. Neither thing the recommendation waited for has happened. Download
progress is still the thing to build, and more so now. `docs/measurements.md` sections 25,
34 and 36.

**How aggressive pronunciation matching should be.** It is built and on by default, but the
real control is per entry: a term must declare `match: phonetic`, and a silent substitution
must then clear four further guards. Everything else becomes a suggestion. The thresholds,
0.86 to apply and 0.08 of margin over the runner-up, were set from a small set of measured
pairs and deserve revisiting against real dictation. Recommended default: leave them, and
revisit once M4 gives suggestions somewhere to appear, because a suggestion nobody can see
is the same as no suggestion.

## On dates

There are none here, and none should be added speculatively. M3 contains at least one
unknown that nobody has measured, which is how reliably text can be inserted into an
Electron window. The order of the milestones is the commitment. The timing is not.
