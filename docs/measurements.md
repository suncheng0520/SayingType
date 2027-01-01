# Measurements

Findings that were produced by running code on a real machine, not by reading documentation.
They are the evidence behind several decisions in `ARCHITECTURE.md`, and they are recorded
here so a later contributor can tell which claims were verified and which were assumed.

Machine: macOS 27.2, Apple Silicon (arm64), Swift 6.4 from Command Line Tools, 2026-09-28.
Reproduce anything here with the snippets in the sections below.

## 1. Toolchain

- Command Line Tools ship stale Swift 5.10 `*.private.swiftinterface` files in BOTH
  `usr/lib/swift/pm/ManifestAPI/PackageDescription.swiftmodule/` and
  `usr/lib/swift/pm/PluginAPI/PackagePlugin.swiftmodule/`.
  The compiler prefers a private interface, so manifests and plugins compile against the
  5.10 API and fail to link against the 6.4 dylib.
- Workaround with no sudo: mirror `$(xcode-select -p)/usr/lib/swift/pm` to a writable
  directory, delete all 4 `*.private.swiftinterface` files, and export
  `SWIFTPM_CUSTOM_LIBS_DIR=<that directory>`. SwiftPM appends `ManifestAPI` / `PluginAPI` itself.
  Implemented by `Scripts/bootstrap-toolchain.sh` + `Scripts/env.sh`.
- With that set, `swift build` and `swift test` both work. Swift Testing is available
  (Testing Library Version 2084, target arm64e-apple-macos14.0).

## 2. Pinyin is free from ICU, with caveats

`CFStringTransform(m, nil, kCFStringTransformMandarinLatin, false)` yields space-separated
toned pinyin. Literal measured output:

    奧德賽 -> ào dé sài        奧德塞 -> ào dé sāi
    卡繆   -> kǎ móu           卡謬   -> kǎ miù
    歐拉馬 -> ōu lā mǎ         奧拉馬 -> ào lā mǎ
    鼠疫   -> shǔ yì           異鄉人 -> yì xiāng rén
    荒謬   -> huāng miù

Tones are encoded as combining diacritics, so NFD decomposition recovers the tone number
(U+0304=1, U+0301=2, U+030C=3, U+0300=4, none=neutral).

CAVEAT, measured: the transform is character-wise with a single default reading and gets
polyphonic characters wrong in context.

    音樂 -> yīn lè    (should be yuè)
    重複 -> zhòng fù  (should be chóng)
    長短 -> zhǎng duǎn (should be cháng)

This is tolerable for our use because both sides of a comparison pass through the same
transform, so the error is a consistent phonetic hash rather than correct pinyin. It is NOT
usable for anything user-facing that must display real pinyin.

## 3. Simplified-to-Traditional is free from ICU, but is script-only

`CFStringTransform` with the identifier `Simplified-Traditional` (or `Hans-Hant`) works.
Measured:

    我昨天读奥德赛跟鼠疫，软件网络视频程序
 -> 我昨天讀奧德賽跟鼠疫，軟件網絡視頻程序

Note the tail: it converts glyphs but NOT vocabulary. 軟件/網絡/視頻/程序 are mainland usage;
Taiwan expects 軟體/網路/影片/程式. ICU gives us the script layer for free and leaves the
Taiwan vocabulary layer to us.

KEY CONSEQUENCE: Taiwan vocabulary mapping is structurally identical to alias-to-canonical
mapping. The dictionary layer can carry it as ordinary entries; no separate OpenCC phrase
engine is required for the MVP.

`CFStringTokenizerCopyBestStringLanguage` returns `zh-Hant` for Traditional input, which
gives a cheap script detector so conversion can be skipped when input is already Traditional.

## 4. THE IMPORTANT NEGATIVE RESULT: phonetic threshold matching does not work

A prototype phonetic metric was built and measured: ICU pinyin, tone extraction, syllable
split into initial/final, Taiwanese-Mandarin confusion sets (zh/z, ch/c, sh/s, n/l, an/ang,
en/eng, in/ing, ...), and syllable-level DP alignment. Measured scores:

    WANT MATCH                              WANT NO MATCH
    0.967  奧德塞 ~ 奧德賽                   0.950  鼠疫 ~ 數億
    0.875  卡謬   ~ 卡繆                     0.950  鼠疫 ~ 書意
    0.783  歐拉馬 ~ 奧拉馬                   0.967  異鄉人 ~ 一箱人
    0.963  卡爾維諾 ~ 卡爾維洛               0.675  鼠疫 ~ 樹葉
    0.986  杜斯妥也夫斯基 ~ 杜思妥耶夫斯基   0.550  康德 ~ 看到

    worst wanted match 0.783 < best unwanted match 0.967

The classes are NOT linearly separable by any threshold on this metric. Tuning the weights
does not fix it: 鼠疫/數億 differ only in the tone of one syllable, which is exactly the size
of difference that 奧德塞/奧德賽 also has, and that one we must accept.

This is a structural property of Mandarin, not a defect of the metric. Short terms are dense
in homophone space.

DESIGN CONSEQUENCES, which the architecture must reflect:

a. Phonetic similarity cannot be the decision criterion on its own. It is a candidate
   generator, never an authority.
b. Precision comes from exact alias matching. That must be the primary mechanism and the
   only one that silently rewrites text by default.
c. Match aggressiveness belongs to the ENTRY, not to a global threshold. A dictionary entry
   must be able to declare its own policy. Two-syllable entries that collide with common
   words (鼠疫) should be `exact` only. Distinctive multi-syllable entries
   (杜斯妥也夫斯基) can safely allow phonetic matching.
d. Additional evidence must gate a fuzzy match: minimum syllable count, a margin over the
   second-best candidate, and contextual support such as a governing verb (讀/看) or another
   resolved entry of the same category nearby.
e. Anything that does not clear the bar is a SUGGESTION surfaced in the UI, not a silent
   substitution. Silently turning 數億 into 鼠疫 would violate "Don't rewrite me."

The prototype source is at phon.swift in this scratchpad and should be carried into the
project as the starting point for the phonetic index, with the guards above added.

## 5. The built-in Chinese segmenter as a "is this already a real word" gate

`CFStringTokenizer` with `kCFStringTokenizerUnitWord` and locale `zh_TW` performs
dictionary-based Chinese word segmentation with no dependency. Measured:

    數億   -> 1 token        樹葉   -> 1 token        鼠疫   -> 1 token
    書意   -> 2 tokens       一箱人 -> 3 tokens       奧德塞 -> 3 tokens
    卡謬   -> 1 token        卡繆   -> 1 token        異鄉人 -> 1 token
    卡爾維諾 -> 3 tokens     杜斯妥也夫斯基 -> 1 token

Acceptance sentence segments as:
    我 / 昨天 / 讀 / 奧 / 德 / 賽 / 跟 / 鼠疫 / 我 / 覺得 / 卡繆 / 對 / 荒謬 / 的 /
    處理 / 跟 / 異鄉人 / 有點 / 不同

Useful as a prior, but NOT a sufficient gate on its own: 卡謬 is in the system lexicon,
so a hard "only fuzzy-match non-words" rule would wrongly block the 卡謬 -> 卡繆 correction.
It does correctly block the dangerous cases 數億 and 樹葉.

## 6. Scoping conclusion for the MVP

Every term in the first acceptance test appears VERBATIM as an alias:
奧德賽, 鼠疫, 異鄉人, 卡繆, 荒謬. Therefore the acceptance test passes on exact alias
matching plus rules alone. Fuzzy matching is not required for the MVP.

Recommended policy, consistent with "Don't rewrite me. Understand me.":

    exact alias match        -> silently applied, always on
    phonetic / fuzzy match   -> produces a SUGGESTION, not a silent edit, by default

Auto-applying a fuzzy match requires ALL of: the entry opts in with an explicit
`match: phonetic` policy, at least 3 syllables, a score above threshold, and the matched
span is not a single token under the ICU segmenter. Under those gates 奧德塞 is corrected
and 數億 is left alone, which is the behaviour the product principle demands.

Ship exact plus rules first. Fuzzy is a later, opt-in, suggestion-first feature.

## 7. WhisperKit 0.18.0, read from the actual checkout

License: MIT (Copyright 2024 argmax, inc.). No proprietary per-target notices found.

Resolved transitive dependencies: swift-argument-parser 1.8.2, swift-asn1 1.7.3,
swift-collections 1.7.1, swift-crypto 4.5.2, swift-jinja 2.5.1, swift-transformers 1.1.9,
yyjson 0.12.0.

Note: 0.18.0 is a much larger package than older 0.9.x. It also ships TTSKit (Qwen3 TTS),
SpeakerKit (Pyannote diarization) and ArgmaxCore targets. Depending only on the `WhisperKit`
product still resolves the whole tree. Pin the version and revisit if build time matters.

Verified signatures:

    open class WhisperKit {                       // a class, NOT an actor
        public init(_ config: WhisperKitConfig = WhisperKitConfig()) async throws

        open func transcribe(
            audioArray: [Float],                  // 16 kHz raw float samples
            decodeOptions: DecodingOptions? = nil,
            callback: TranscriptionCallback = nil,
            segmentCallback: SegmentDiscoveryCallback? = nil
        ) async throws -> [TranscriptionResult]

        open func transcribe(
            audioPaths: [String],
            decodeOptions: DecodingOptions? = nil,
            callback: TranscriptionCallback = nil
        ) async -> [[TranscriptionResult]?]
    }

    open class WhisperKitConfig {                 // open class with mutable vars
        public init(model: String? = nil, downloadBase: URL? = nil, modelRepo: String? = nil,
                    modelToken: String? = nil, modelEndpoint: String? = nil,
                    modelFolder: String? = nil, computeOptions: ModelComputeOptions? = nil,
                    verbose: Bool = true, prewarm: Bool? = nil, load: Bool? = nil,
                    download: Bool = true, useBackgroundDownloadSession: Bool = false)
        public var voiceActivityDetector: VoiceActivityDetector?
        public var audioInputConfig: AudioInputConfig?
    }

    public struct DecodingOptions: Codable, Sendable {
        var task, language, temperature, temperatureIncrementOnFallback,
            temperatureFallbackCount, sampleLength, topK, usePrefillPrompt, usePrefillCache,
            detectLanguage, skipSpecialTokens, withoutTimestamps, wordTimestamps,
            maxInitialTimestamp, maxWindowSeek, clipTimestamps, windowClipTime,
            promptTokens: [Int]?, prefixTokens: [Int]?, suppressBlank, supressTokens,
            compressionRatioThreshold, logProbThreshold, firstTokenLogProbThreshold,
            noSpeechThreshold, concurrentWorkerCount, chunkingStrategy
    }

Key consequences:
- Vocabulary biasing goes through `promptTokens: [Int]?`, which is TOKEN IDS, not text.
  The Context Engine must therefore reach the tokenizer to encode a vocabulary hint.
  This is the concrete seam between Context Engine and ASR.
- `language` is a plain String, so the zh / zh-TW question is ours to resolve.
- VAD and chunking already exist in-package: `EnergyVAD`, `VADAudioChunker`,
  `ChunkingStrategy.vad`, plus `AudioStreamTranscriber` for realtime.
- `WhisperKit` is an `open class`, not an actor, so our engine wrapper owns the isolation
  story under Swift 6 strict concurrency.

## 8. Toolchain workaround gotcha, learned the hard way

The mirror pointed to by SWIFTPM_CUSTOM_LIBS_DIR must contain ONLY `ManifestAPI` and
`PluginAPI`. Mirroring the whole `usr/lib/swift/pm` directory also copies
`SwiftBuild.framework`, `XCBuild.framework`, `llbuild` and the IndexStoreDB frameworks.
Those resolve helper paths relative to their own bundle location, so once they are loaded
from the mirror the build stops finding the Swift Testing macro plugin and every
`swift test` fails with:

    error: external macro implementation type 'TestingMacros.TestDeclarationMacro' could not
    be found for macro 'Test'; plugin for module 'TestingMacros' not found

Build still succeeds in that state, so the breakage only shows up in tests. Keep the mirror
minimal.

## 9. Verified baseline in the repo

Package name is set explicitly to "Dictation" because the enclosing directory name contains
spaces. With `source Scripts/env.sh`:

    swift build   -> Build complete   (SayingTypeCore, WhisperKitEngine, SayingTypeCLI)
    swift test    -> 1 test passed    (Swift Testing)
    swift run sayingtype -> prints "dictation 0.0.1"

Targets, with the dependency rule that keeps the core testable without audio or GUI:
    SayingTypeCore      Yams only. No AppKit, no AVFoundation, no WhisperKit.
    WhisperKitEngine   SayingTypeCore + WhisperKit. The ONLY target importing WhisperKit.
    SayingTypeCLI       SayingTypeCore + WhisperKitEngine + ArgumentParser.
    SayingTypeCoreTests SayingTypeCore only, so tests stay fast and hermetic.

Root `dictionary/` and `rules/` stay OUTSIDE the SwiftPM targets, because SwiftPM resources
must live inside a target directory and the user-facing layout puts them at the repo root.
Tests locate them from #filePath; Scripts/make-app.sh copies them into the .app bundle.

## 10. REAL end-to-end ASR output, measured

Test audio was synthesised with the built-in Taiwanese Mandarin voice, which is reproducible
and needs no recorded fixture:

    say -v Meijia -o a.aiff "<sentence>"
    afconvert -f WAVE -d LEI16@16000 -c 1 a.aiff a.wav     # WhisperKit wants 16 kHz mono

Voice availability matters: `Meijia`, `Tingting` and `Li-mu` render correctly (~6.6 s for the
acceptance sentence). `Eddy` and `Flo` silently produce a 0.01 s file, so always assert on
duration after synthesising.

### openai_whisper-base, language "zh"

    truth  我昨天讀奧德賽跟鼠疫，我覺得卡繆對荒謬的處理跟異鄉人有點不同。
    got    我昨天獨奧的賽跟數義,我覺得卡妙對荒謬的處理,跟異鄉人有點不同。

    truth  我在用 Ollama 跑本地模型，也試過 WhisperKit 跟 ComfyUI。
    got    我在用Alemma-Tao本地模型,也是过Wisper,Feddincom.fi

Load 39.5 s cold (download plus Core ML specialisation). Inference 0.15-0.18 s for 6.6 s of
audio, so decoding is not the latency problem; model load is.

### What this proves

a. `language: "zh-TW"` yields EMPTY output. It is not a valid Whisper language code.
   Use `"zh"`. Traditional output must be achieved by other means.
b. Simplified characters really do leak in: 也試過 came back as 也是过. Script normalisation
   is required, confirmed empirically rather than assumed.
c. Punctuation comes back MIXED: half-width "," next to full-width "。" in the same sentence.
   Punctuation normalisation is a real rule-engine job, not a hypothetical one.
d. The real error modes are exactly the hard ones predicted in section 4:
       奧德賽 -> 奧的賽    three syllables, phonetically identical after tone stripping
       鼠疫   -> 數義      the 數-collision, though the output is NOT the common word 數億
       卡繆   -> 卡妙      one syllable differs
       讀     -> 獨        a plain verb, not a dictionary term at all
e. IMPORTANT CORRECTION to section 6. Exact alias matching is enough to pass the written
   acceptance test, whose input is clean text, but it is NOT enough for real audio. None of
   奧的賽, 數義 or 卡妙 is an alias. Phonetic matching is required for the product to work
   on speech. It should still be suggestion-first for risky cases, but it cannot be deferred
   out of the MVP the way section 6 suggested.
f. Mixed Chinese-English technical vocabulary collapses completely on the base model:
   Ollama -> "Alemma-Tao", ComfyUI -> "Feddincom.fi", WhisperKit -> "Wisper". These are the
   project's core use case, which makes `DecodingOptions.promptTokens` vocabulary biasing
   a first-class MVP feature rather than a nice-to-have, and makes model choice critical.
g. `transcribe(audioPaths:decodeOptions:)` is NOT throwing; it returns
   `[[TranscriptionResult]?]`, so failures surface as nil entries and must be checked.

## 12. Model comparison with and without vocabulary biasing

All three models, both fixtures, prompt on and off. Load time is cold, including Core ML
specialisation for the Neural Engine.

| model | size | cold load | biased accuracy |
|---|---|---|---|
| openai_whisper-base | 146 MB | 11 s | proper nouns all recovered, some ordinary words still wrong |
| openai_whisper-small | 477 MB | 23 s | essentially correct; only 試 heard as 是 |
| openai_whisper-large-v3-v20240930_turbo_632MB | 627 MB | 139 s | **empty output** |

### openai_whisper-small, the recommended default

    truth            我昨天讀奧德賽跟鼠疫，我覺得卡繆對荒謬的處理跟異鄉人有點不同。
    no prompt        我昨天讀奥德塞跟蜀翼,我覺得卡妙對荒謬的處理,跟異鄉人有點不同。
    with vocabulary  我昨天讀奧德賽跟鼠疫,我覺得卡繆對荒謬的處理,跟異鄉人有點不同。

    truth            我在用 Ollama 跑本地模型，也試過 WhisperKit 跟 ComfyUI。
    no prompt        我在用Alema跑本地模型,也是過Whisper, Fit跟Comfy UI。
    with vocabulary  我在用Ollama跑本地模型,也是過WhisperKit跟ComfyUI。

With biasing on, everything the pipeline still has to fix is formatting: half-width commas,
the missing 《》 and 「」, and Chinese-Latin spacing. That is precisely the division of
labour the architecture assumes, measured rather than assumed.

Note 奥 in the unbiased line. That is the Simplified form, inside otherwise Traditional
output, which is the script normalisation case again.

### The turbo model fails on the feature the product depends on

    no prompt        我昨天讀奥德塞跟鼠疫我觉得卡妙对荒谬的处理跟一厢人有点不同
    with vocabulary  <empty>

Three separate problems. Unbiased output is almost entirely Simplified. It carries no
punctuation at all, so punctuation would have to be reconstructed rather than normalised.
And supplying `promptTokens` makes it return nothing, for both fixtures, reproducibly.

It also took 139 seconds to load, against 23 for small.

**Decision: default to `openai_whisper-small`.** Quantised large-v3-turbo is not a safe
default for this product, whatever its published benchmark numbers, because the benchmark
does not exercise prompt biasing. Before offering any model in the interface, test it with
biasing on; the useful ranking is not the published one. The empty-output behaviour is worth
reporting upstream to WhisperKit.

### Why this matters beyond model choice

Bigger is not better here. A 146 MB model with the user's vocabulary injected beat a 627 MB
model without it, by a wide margin, and beat it on latency by an order of magnitude at load.
Effort spent on the Context Engine buys more than effort spent on model size.

## 13. Simplified-to-Traditional conversion is safe on already-Traditional text

The usual objection to a blanket script conversion is the one-to-many characters, where a
single Simplified glyph corresponds to several Traditional ones and a naive converter picks
the wrong sibling. Tested against ICU's `Simplified-Traditional` transform, every one of
these already-correct Traditional words came back unchanged:

    以後  乾淨  主幹  頭髮  發現  這裡  公里  麵包  面對  松樹  放鬆

covering 后/後, 干/乾/幹, 发/髮/發, 里/裡, 面/麵 and 松/鬆.

So conversion can be applied unconditionally without a script detector in front of it. Text
that is already Traditional produces no edits at all, which also means the interface has
nothing spurious to explain to the user. This is asserted by a test, so a future toolchain
change that breaks the property will be caught rather than silently corrupting text.

The property that does NOT hold is vocabulary. `软件网络视频程序` converts to
`軟件網絡視頻程序`, not to the Taiwan wording `軟體網路影片程式`. That gap is filled by
ordinary dictionary entries in `dictionary/global.yaml`, and is covered by its own test so
the two layers cannot silently start disagreeing about whose job it is.

## 14. End to end, from audio, through the whole pipeline

`sayingtype transcribe` on the synthesised acceptance audio, `openai_whisper-small`, writing
profile, dictionaries `global books people ai projects/camus`:

    spoken       我昨天讀奧德賽跟鼠疫，我覺得卡繆對荒謬的處理跟異鄉人有點不同。
    recognised   我昨天讀奧德賽跟鼠疫,我覺得卡繆對荒謬的處理,跟異鄉人有點不同。
    written      我昨天讀《奧德賽》和《鼠疫》，我覺得卡繆對「荒謬」的處理，跟《異鄉人》有點不同。

    model load 22.5 s cold, recognition 1.07 s for 6.6 s of audio, 19 terms biased.

Every proper noun survived recognition intact, which is the vocabulary prompt doing its
work. The dictionary then applied all five substitutions and the rules fixed two commas and
the conjunction. The second 跟 was left alone, which is the case the whole span-aware rule
design exists for.

The only difference from the written acceptance sentence is a comma after 處理 that Whisper
inserted and the user did not say. Converting it to full width is right; deleting it would
be deciding the user did not pause, which is not the pipeline's call to make.

### A layering bug this run found

An earlier run of the same command produced `跟「《異鄉人》」有點不同`.

The Context Engine had been sending canonical forms into the decoder prompt, brackets and
all. The model learned to emit brackets, chose the wrong pair, returned `「異鄉人」`, and the
dictionary then wrapped its contents again.

The fix was not to teach the resolver about mismatched brackets. It was to stop sending
written forms to a component whose job is to hear words. `DictionaryEntry.spokenForm`
strips enclosing marks, so the prompt contains 異鄉人 and every formatting decision stays
with the layer that owns it. The general lesson is worth keeping: when a bug appears at a
boundary, check whether something crossed it that should not have.

## 15. SwiftUI's `@State` does not compile on this machine

Verified with a three-line file and `swiftc`, independently of the build system:

    struct Probe: View { @State private var count = 0; var body: some View { Text("\(count)") } }

    error: external macro implementation type 'SwiftUIMacros.StateMacro' could not be found
    for macro 'State()'; plugin for module 'SwiftUIMacros' not found

The macro plugins the Command Line Tools ship are:

    libObservationMacros.dylib   libSwiftMacros.dylib   testing/

`SwiftUIMacros` is not among them, so `@State`, `@Binding`'s macro forms, `#Preview` and
`@Entry` are all hard compile errors. `@Observable` does compile, because its plugin is
present.

This constrains the app layer and needs a decision before M3 starts. The options, with what
each costs:

1. **Build the interface in AppKit.** No SwiftUI macros, so nothing is blocked. A menu-bar
   item, a non-activating HUD panel and a settings window are all straightforward in AppKit,
   and the HUD's must-not-take-focus requirement is easier to satisfy there. Costs the
   declarative style the project brief asked for.
2. **SwiftUI without `@State`.** Possible, but `@State` is the standard way a view owns an
   `@Observable` model, so ownership has to come from a singleton or the environment
   instead. Workable for a small interface; unusual enough to confuse a contributor.
3. **Install Xcode.** Ships `SwiftUIMacros` and removes the whole problem, along with the
   `SWIFTPM_CUSTOM_LIBS_DIR` workaround. Costs a large download and takes the project off
   its current Command-Line-Tools-only footing.

Recommended default if nobody decides: option 1 for the HUD and menu bar, because the
focus behaviour argues for AppKit anyway, and revisit for the settings window.

## 16. Dependency migration: WhisperKit 0.18.0 to argmax-oss-swift 1.1.0

Measured by resolving and building both.

| | pins resolved | clean build |
|---|---|---|
| WhisperKit 0.18.0 | 9 | 24 s |
| argmax-oss-swift 1.1.0 | 3 | 8.6 s |

The 0.18.0 tree pulled in swift-transformers, swift-jinja, swift-collections, swift-crypto,
swift-asn1 and yyjson. Version 1.1.0 vendors the parts of swift-transformers it needs under
`Sources/ArgmaxCore/External`, with per-file provenance headers and an Apache-2.0 NOTICES
file, which removes all six. What remains is the package itself, swift-argument-parser and
Yams, both of which this project depends on directly.

For a tool whose central promise is that nothing leaves the machine, a supply chain of three
is worth having over one of nine. Two of the removed packages were crypto libraries.

The migration needed no code changes. `WhisperKitConfig(model:verbose:prewarm:load:download:)`,
`DecodingOptions(verbose:task:language:)`, `promptTokens` and `usePrefillPrompt` all compile
unchanged, and the end-to-end audio run produces byte-identical output. The package is pinned
with `exact:` so that an upgrade is a deliberate act with a test run behind it.

Licence: MIT (argmax, inc.), with Apache-2.0 for the vendored Hugging Face portions. Only the
`WhisperKit` product is linked; `ArgmaxOSS` and `TTSKit` are not used. Recorded in
`THIRD-PARTY-NOTICES.md`.

## 17. What the phonetic layer actually does, and why it is built this way

Section 4 showed that no threshold separates the pairs that must be corrected from the pairs
that must be left alone. The implementation takes that seriously rather than picking a
number and hoping.

Similarity is computed the way the prototype did: ICU pinyin, tone read from the combining
diacritic, each syllable split into initial and final, Taiwanese-Mandarin confusion sets, and
a dynamic-programming alignment over syllables. That produces a score, and a score alone
decides nothing.

A silent substitution requires ALL of:

| Guard | Why |
|---|---|
| the entry declares `match: phonetic` | `《鼠疫》` is `exact`, so no sound can ever reach it |
| at least 3 syllables | two-syllable terms collide with too much ordinary vocabulary |
| score at or above 0.86 | merely close is not close enough to act on |
| at least 0.08 clear of the runner-up | a crowded corner of homophone space is a coin flip |
| the text is not one word to the ICU segmenter | if the user said a real word, they said it |

Anything that clears 0.78 but fails a guard becomes a suggestion carrying the reason it was
not applied. Nothing below 0.78 is considered at all.

Measured behaviour:

    我昨天讀澳德賽    -> 我昨天讀《奧德賽》     applied; identical pronunciation, 3 syllables
    我昨天讀奧德瑟    -> unchanged, suggested   third syllable differs by more than a tone
    那裡有數億隻老鼠  -> unchanged              數億 is one word to the segmenter
    我讀了蜀翼        -> unchanged              《鼠疫》 is exact-only and unreachable by sound

The segmenter guard is a prior, not a proof. `卡謬` is in the system lexicon too, so a
correction we would like to make is blocked and surfaces as a suggestion. That is the right
direction to be wrong in: the cost of a missed correction is a suggestion the user clicks,
and the cost of a wrong one is words they never said.

### The alias path is preferred over the phonetic path

An error we have actually observed is recorded as an exact alias and marked `# observed`,
not left to sound-alike matching. `數義` came from a real recognition run and is now an alias
of `《鼠疫》`, which is safe precisely because it is written down once rather than inferred
every time. Acceptance case 002 passes on that path, with no phonetic matching involved.

Pronunciation matching is for errors nobody has written down yet.

## 18. Investigating a report of long dictation being truncated or lost

A user reported that longer utterances were either cut off or produced nothing at all, and
that the result had awkward spots such as 剪貼布 for 剪貼簿.

### What the truncation was not

Reproduced against a 42-second synthesised passage of 200 characters, the whole way through:

| path | result |
|---|---|
| file API, `transcribe(audioPaths:)` | full text, 99.5% of characters correct |
| array API, `transcribe(audio:)`, the one the app uses | identical |
| text pipeline on the resulting transcript | full text, nothing dropped |

So neither recognition nor the pipeline truncates long input, and the two API paths behave
the same. One earlier measurement in this session that appeared to show empty output was a
fault in the test harness: several `swift run` invocations in a loop collided on SwiftPM's
build lock and returned nothing. Invoking the built binary directly is the way to measure.

### What it probably is, and the change that makes it answerable

The remaining candidate is insertion. The text reaches the cursor through the Accessibility
API, falling back to a paste, and both can fail or partly fail in ways that look exactly like
the recogniser having heard nothing. From the user's side, a refused write, a paste that
landed elsewhere and an application that accepted only part of a long string are
indistinguishable from silence, and the sentence is gone either way.

That is now addressed directly rather than guessed at. Every utterance shows a result panel
with the corrected text, the recognised text beside it when they differ, a count of
corrections and suggestions, and a Copy button. Nothing a person says can vanish without
trace, and a wrong word can be attributed to mishearing or to a correction that should not
have fired, which is what makes the next report diagnosable.

A related fault was found while reading that path. `insertViaAccessibility` verified its work
by checking that the field afterwards contained the inserted text, and returned false when it
did not, which fell through to the paste fallback. For an application that accepts only part
of a long string, that meant inserting the sentence a second time. It now treats any change
to the field as done, so a partial insertion stays partial and visible instead of becoming a
duplicate the user has to untangle.

### VAD chunking

`DecodingOptions.chunkingStrategy` was never set, so long audio was split at Whisper's fixed
30-second boundary. That cuts mid-phrase. It is now `.vad`, which splits on silence instead.
Measured on the 42-second passage, against the ground truth and ignoring punctuation:

| strategy | character errors |
|---|---|
| none | 1 of 183 |
| `.vad` | 1 of 183 |

No accuracy cost, and boundaries now fall where the speaker paused.

### The awkward output

`剪貼布` for `剪貼簿` is an exact homophone, and the system's own segmenter confirms why it
is safe to rewrite: `剪貼簿` is one token, while `剪貼布` splits into `剪` and `貼布`, so it
is not a word. It is now an alias, marked as observed, along with a few others of the same
shape.

Reading the long transcript turned up a second awkwardness that had not been reported:
`這種荒謬感` came out as `這種「荒謬」感`. The concept entry for `荒謬` was firing inside the
ordinary noun `荒謬感`. The segmenter cannot help here, since it splits `荒謬感` into `荒謬`
and `感`, so from its point of view the term really is present.

Dictionary entries can now declare `notFollowedBy` and `notPrecededBy`. The concept entry
uses them to stay off `荒謬感` and off adjectival use such as `很荒謬` and `太荒謬`. A
refused position falls through to a shorter candidate rather than ending the scan, so a term
later in the sentence is still found. Measured:

    我覺得卡繆對荒謬的處理      -> 我覺得卡繆對「荒謬」的處理
    這種荒謬感到底是從哪裡來的  -> unchanged
    這也太荒謬了                -> unchanged
    那種荒謬感讓我想到奧德賽    -> 那種荒謬感讓我想到《奧德賽》

### Model choice, re-measured with a long passage

| model | size | cold load | character errors |
|---|---|---|---|
| openai_whisper-small | 477 MB | 22 s | 1 of 183 |
| openai_whisper-large-v3_947MB | 947 MB | 82 s | 2 of 183 |
| openai_whisper-large-v3-v20240930_626MB | 626 MB | 211 s | 3 of 183 |
| openai_whisper-large-v3-v20240930_turbo_632MB | 632 MB | 139 s | empty output |

Both unquantised and quantised `large-v3` accept a vocabulary prompt. Only the **turbo**
variant returns nothing, so the fault is specific to that build rather than to quantisation.

Neither is a better default. On this passage the ordering runs the opposite way to size: 1
error for small, 2 for large-v3, 3 for the quantised v20240930, whose 211-second cold load
makes it unusable for dictation whatever its accuracy. Size is not the axis that matters
here; the vocabulary prompt is, and `small` already takes it.

The caveat matters more than the numbers. This is synthesised speech, which is cleaner and
more even than a real voice, so the ranking may well invert for any particular person. The
model is therefore offered in the menu rather than fixed, with its size and load cost stated,
so someone whose own recordings come out badly on `small` can try a larger one without
rebuilding anything.

---

## 19. Whether a small local LLM can correct what the dictionary cannot

The dictionary and the rule engine share a structural limit, and acceptance case 002 states
it in its own notes: `獨` stays `獨` even though the speaker said `讀`, because that is an
ASR error in an ordinary verb that no dictionary can reasonably enumerate. Proper nouns are a
finite list. Ordinary Chinese homophones are not. The question measured here is whether a
small local model can close that gap without becoming a rewriter.

Everything below ran against Ollama 0.34.4 with the models already installed on this
machine, with `temperature: 0`, the task framed as five numbered prohibitions plus two
worked examples, and six inputs: four taken from real recognition output or real dictated
bug reports, one already-correct control, and one 100-character passage.

### Reasoning models are disqualified by latency, not by accuracy

| model | resident | per utterance | usable |
|---|---|---|---|
| qwen3:1.7b | 6.4 GB | 0.2 s | no: corrected nothing at all |
| qwen3:4b | 23 GB | 4–38 s | no: reasons instead of answering |
| gemma4 (thinking on) | 9.5 GB | 7.2 s | no: spends the whole budget thinking |
| **gemma4 (thinking off)** | **9.5 GB** | **0.74–1.56 s** | **yes** |

`qwen3:4b` can identify the errors — its reasoning contains "在中文中，剪貼布 通常應該是
剪貼簿" — but it will not stop explaining itself. Neither Ollama's `think: false`, nor the
`/no_think` soft switch, nor raw ChatML with the `<think>` block pre-closed suppressed it;
all three leave the reasoning in the `content` field, where it either overruns the token
budget or has to be scraped out of prose. For a corrector that sits between the key release
and the visible text, seconds of deliberation are disqualifying regardless of quality.

`qwen3:1.7b` is fast enough at 0.2 s and fixed none of the six cases, changing only
half-width commas to full-width, which is the rule engine's job. There is a capability floor
for this task and 1.7B is below it.

Note the resident figures are dominated by the KV cache, not the weights: `qwen3:4b` is a
2.5 GB download that occupies 23 GB because its default context is 131072 tokens. A
dictation corrector needs about 2048.

### What the working configuration actually does

`gemma4` with thinking off, `num_ctx: 2048`, sole resident model, 0.4 s to first call warm:

| case | in | out | time |
|---|---|---|---|
| 002 raw ASR | 我昨天**獨**奧的賽跟數義… | 我昨天**讀**奧的賽跟數義… | 0.85 s |
| dictated bug report | …複製到剪貼**布** | …複製到剪貼**簿** | 0.78 s |
| already correct | (unchanged) | (unchanged) | 0.99 s |
| rambling speech | 那個我就是想說…你覺得勒 | (unchanged) | 0.74 s |
| technical | …**他**就會開始**辯**識… | …**它**就會開始**辨**識… | 0.77 s |
| 100 characters | (unchanged) | (unchanged) | 1.56 s |

Four results matter here. It fixed `獨`→`讀`, the case this repository had already recorded
as uncoverable. It fixed `剪貼布`→`剪貼簿` and `辯識`→`辨識`, both real observed errors. It
left the already-correct control alone, and — the one that decides whether this is shippable
at all — it left the rambling colloquial sentence completely alone, including `那個`, `就是`
and `你覺得勒`. A model that cannot resist tidying speech would be unusable here whatever its
error rate.

### The guard that bounds it, and the hole in that guard

An ASR error is by definition a homophone error, so an LLM correction can be checked rather
than trusted: diff its output against its input and reject every changed span whose
`Pinyin.coarseKey` differs. `Pinyin` already exists for the phonetic matcher. Measured
against the candidate edits:

| from | to | verdict | |
|---|---|---|---|
| 獨 | 讀 | pass | `du` = `du` |
| 剪貼布 | 剪貼簿 | pass | `jian-tie-bu` = `jian-tie-bu` |
| 辯識 | 辨識 | pass | `bian-shi` = `bian-shi` |
| 跟 | 和 | **blocked** | `gen` ≠ `he`, rule-engine territory |
| 很荒謬 | 「荒謬」 | **blocked** | punctuation added |
| 怪怪的 | 有些奇怪 | **blocked** | `guai-guai-de` ≠ `you-xie-qi-guai` |
| 我覺得 | 我認為 | **blocked** | rewording |
| 你覺得勒 | 你覺得呢 | **blocked** | `lei` ≠ `ne` |
| 他 | 它 | **pass** | `ta` = `ta` — see below |

The guard does what it was meant to do: every rewording, every added bracket and every
content change fails it, because changing meaning in Chinese almost always changes sound.
That converts a probabilistic layer into a bounded one. It cannot add content, cannot reword
and cannot restyle, which is to say it cannot violate "Don't rewrite me."

It has one measured blind spot, and `他`→`它` is it. Same sound, so the guard passes it, but
it is a style preference rather than an error: `他` for inanimate subjects is ordinary in
Taiwanese writing, and the model's view of correctness is not automatically the user's. The
same applies to `的`/`得`/`地` and `在`/`再`, except that those are a genuine error class
people do want fixed. So the pronunciation guard is necessary and not sufficient, and the
remaining cases are a short list of pronouns and particles that are either left alone or
routed to the suggestion channel rather than applied silently — the same posture the phonetic
matcher already takes in section 17.

The guard also has false negatives, visible in the table above: `卡妙`→`卡繆` is blocked
because the ICU transform gives one default reading per character and returns `mou` for 繆.
That direction of failure is the safe one, and the dictionary covers that case anyway.

### What this costs, and what it earns back

9.5 GB resident, held warm, for a tool whose entire proposition is that nothing leaves the
machine. That is the real objection, not accuracy: 9.5 GB alongside a 477 MB speech model to
fix homophones is a steep trade, and the next measurement needed is a small non-reasoning
model in the 2–4 GB class, which is not currently installed here.

What makes the trade defensible is that each surviving correction is a dictionary-entry
candidate. `剪貼布`→`剪貼簿` only has to be discovered once; recorded as an observed alias it
is then fixed deterministically, offline, in microseconds, forever. Used that way the model
is a way of finding entries rather than a layer the product depends on, and it can be turned
off without the dictation getting worse than it was.

---

## 20. Six months of the user's own corrections, and what they overturn

Section 19 proposed gating an LLM corrector by requiring every changed span to preserve
pronunciation: accept the edit only when `Pinyin.coarseKey` matches. The user then pointed at
a hand-maintained correction set of their own, a dictionary file and a rules file from an
earlier project, built between 2026-04 and 2026-09 against five or more ASR engines. It is
263 dictionary entries, 122 of which carry the observed misrecognition in a comment with its
date and the engine that produced it, plus 84 unconditional replacements and 13
context-scoped ones.

Those files are private and are not in this repository. This section reports figures
measured over them and describes entries without quoting any.

That is real labelled data for exactly the question section 19 was guessing at, and it says
the proposed guard is wrong.

### The strict pronunciation guard rejects 70% of real corrections

Running all 84 verified pairs through `Pinyin` and `PhoneticMatcher.similarity`:

| gate | admits | |
|---|---|---|
| `coarseKey` equality (what section 19 proposed) | 26 / 84 | **30%** |
| similarity ≥ 0.86 (the matcher's current apply threshold) | 46 / 84 | 54% |
| similarity ≥ 0.78 (its candidate threshold) | 56 / 84 | 66% |
| similarity ≥ 0.70 | 68 / 84 | 80% |
| similarity ≥ 0.60 | 78 / 84 | 92% |

Real ASR errors are not strict homophones. They drift in initial, final and tone at once,
and sometimes garble a whole phrase. The six lowest-scoring pairs:

| what was misheard | similarity |
|---|---|
| a two-character word, heard as two syllables that form no word | 0.38 |
| a four-character proper name, heard as an everyday question | 0.47 |
| a two-character term, both syllables drifted | 0.51 |
| a four-character film title, heard as four unrelated characters | 0.53 |
| a person's given name, both syllables drifted | 0.62 |
| a three-character technical term, one syllable replaced | 0.69 |

So the guard would have to sit near 0.60 to admit what this user actually wants fixed, and a
threshold that low admits very nearly anything. This is section 17's conclusion arriving a
second time from the other direction: phonetic similarity does not separate must-fix from
must-not-touch in Mandarin. It could not be made to do so for the dictionary, and it cannot
be made to do so as an LLM gate either.

### Two entries that settle the automation question

The pair that scores 0.38 is not a phonetic correction at all. It is right only because
the speaker remembered what they had said. No model proposed it, no guard can validate it,
and a model that produced it unprompted would be making exactly the kind of semantic guess
this product forbids.

Another entry, which the user annotated as a spelling preference, is not an error correction
either. Both of its sides are real words; the user chose to write one of them. A model
cannot know that, and would be wrong to assume it.

Both say the same thing. The judgement cannot be automated, and the reason is not that models
are weak. It is that the information needed to make the call — what the speaker meant, and
which of two valid forms they prefer — exists only in the speaker.

### What the data does support

The split between unconditional and context-scoped replacements is 84 to 13, so **87% of six
months of corrections are lexical**: whole wrong words that a dictionary can own permanently
and fix offline in microseconds. Only 13 needed a regex and a surrounding context. Section
19's recommendation to take the lexical class first was a guess from synthesised speech; this
confirms it from real use.

It also confirms the architecture by independent convergence. The maintenance rules written
at the top of the user's own rules file before this project existed, in paraphrase:

- add an unconditional replacement reluctantly, never on the strength of one error
- write a context-scoped pattern conservatively, and prefer a miss to a false hit
- give every rule a note saying where it came from

These are the suggestion-first posture, the conservative-matching rule and the observed-alias
provenance note that this repository arrived at separately. The header of their dictionary
file states the prompt-length constraint that section 10 measured. Two people solving this
independently produced the same three rules, which is the best evidence available that they
are not arbitrary.

### Consequence for the LLM layer

The runtime corrector of section 19 loses most of its justification. What remains defensible
is the model as a labour-saving device over data the user has already judged: extracting the
122 evidence-bearing comments into machine-readable aliases, clustering new misrecognitions
across transcripts, and drafting entries in the schema for review. Proposing, never deciding.

One migration conflict to settle first: this user writes 加繆, 薩特 and 弗洛伊德, the mainland
translations, because the courses and authors they follow use them. `dictionary/people.yaml`
here declares 卡繆 canonical, from the project brief. Loading both would have the dictionary
fighting the speaker's own vocabulary, which is the one thing it must never do.

---

## 21. Invented text, and output that changed on every run

Two user reports that turned out to be one fault. Long or hesitant dictation sometimes came
back mangled at the front, and once came back carrying a sentence nobody had said:

```
(記者：這段是自屋的講)
```

That is not a mishearing. It is subtitle boilerplate from Whisper's training data, emitted
when the decoder has nothing confident to say.

### What was actually happening

WhisperKit already sets the quality guards this repository had assumed were missing:
`compressionRatioThreshold` 2.4, `logProbThreshold` -1.0, `firstTokenLogProbThreshold` -1.5,
`noSpeechThreshold` 0.6. They were never the problem. The line after them was:

```swift
temperatureFallbackCount: Int = 5
temperatureIncrementOnFallback: Float = 0.2
```

Begin a sentence unclearly and `firstTokenLogProbThreshold` rejects that window, exactly as
designed. The retry then runs at temperature 0.2, then 0.4, and so on: **sampling**, where
the first attempt was greedy. So the guard that detects a bad start hands the audio to a
procedure that invents, and what arrives is not what was misheard but what the model was
willing to make up. The user's symptom, that an unclear start produces wrong text rather than
approximate text, is this mechanism exactly.

It also means identical input produced different output, which Correct mode promises it will
not.

### Measured, 118 seconds of speech, three identical runs each

| `temperatureFallbackCount` | run 1 | run 2 | run 3 | stable? |
|---|---|---|---|---|
| 5 (WhisperKit's default) | 16/18 | 16/18 | 10/18 | no, all three differ |
| **0** | **17/18** | **17/18** | **17/18** | **byte-identical** |

Determinism cost nothing and bought accuracy, so zero is now the default. The option remains
exposed as `--fallbacks` because that is how this was measured and how it would be
re-measured against a real voice.

### A measurement that was wrong, and why

The first pass at this reported that sentences ten through eighteen were being dropped
entirely. They were not. The detection counted occurrences of `第十句`, and Whisper had
rendered the later ones `第10句`. The transcription was complete; the harness was broken.

The lesson is the one from the `swift run` build-lock artifact in section 18, arriving again:
when a measurement of a probabilistic system shows a clean, suspiciously structured boundary,
suspect the instrument before the subject. A real truncation does not usually begin exactly
at the tenth of eighteen items. Both times the tell was the same — the result was too tidy.

A phrase that recurs identically in every sentence, counted, is a better instrument than a
per-sentence marker the model is free to spell two ways.

---

## 22. Script conversion rewrites text that was already Traditional

Found on 2026-12-16 while checking an import of real corrections, not by looking for it. One
of 84 imported aliases never applied, and one canonical term came out differently on a second
pass. Both traced to the stage before the dictionary.

Section 13 concluded that conversion is safe on already-Traditional text. It tested eleven
words built on the classic one-to-many pairs, and ICU does handle those. It is not true in
general. 313 words that are already correct Taiwan Traditional, each built on a character
that is also the Simplified form of something else, were put through `Simplified-Traditional`.
39 came back changed.

| what was said | what conversion wrote | |
|---|---|---|
| 沉默, 沉重, 沉思, 沉澱 | 沈默, 沈重, 沈思, 沈澱 | wrong in Taiwan usage: 沈 is the surname |
| 干擾 | 乾擾 | not a word |
| 寒舍, 農舍, 舍監 | 寒捨, 農捨, 捨監 | not words; 宿舍 and 校舍 survive |
| 老么 | 老麼 | not a word |
| 了解, 公布, 宣布, 欲望, 借口, 厘清 | 瞭解, 公佈, 宣佈, 慾望, 藉口, 釐清 | a valid variant, but not what was said |
| 内, 户, 税, 脱, 温 | 內, 戶, 稅, 脫, 溫 | correct: these are not Taiwan forms |

Through the whole pipeline, `他很沉默也不想干擾別人` comes out `他很沈默也不想乾擾別人`.
Every engine is affected equally, because this happens after recognition.

### Why it is not simply fixed here

The obvious repair is to convert a character only when it is not a standard Traditional
character, taking Big5 as the standard. That fails the other way. The characters ICU gets
wrong are valid in both scripts, and so are many of the commonest Simplified ones: 么, 后, 里,
几, 干, 面, 只, 万 and 与 are all in Big5. Gating on "the sentence contains at least one
unmistakably Simplified character" was tried against eighteen short Simplified sentences and
left six of them unconverted, among them `什么`, `怎么了`, `那么好` and `里面有什么`.

So there are two error classes pulling against each other, and which is commoner depends on
how often this user's engine emits Simplified text at all. That is a question for real
recordings, which is what `sayingtype bench` is for: its starter sentences include 沉默,
干擾, 了解 and 公布 on purpose. No rule was changed on a guess.

### What was changed

Dictionary terms no longer depend on the answer. `TermDictionary` now indexes each form both
as written and as conversion would leave it, so a term or alias is found either way, and a
form somebody wrote always outranks a derived one. After that: 84 of 84 imported corrections
apply, the result is stable on a second pass, and 382 of 382 listed terms come through
exactly as written.

What remains is ordinary words that are in no dictionary, which is most of them.

### The instrument

`sayingtype bench-record` records a person reading a list of sentences and keeps each
sentence beside its recording. `sayingtype bench` runs every recording through each engine by
the same array API the app uses, after one unmeasured call so that load-time costs are not
charged to the first sentence, and reports character error rate before and after the
dictionary, exact sentences, median and slowest latency, and speed. Punctuation, spacing and
case are not counted; numerals are, so sentences with numbers are best left out, for the
reason section 21 gives.

Checked against the synthesised fixtures with `openai_whisper-base`: 21.9% recognised, 15.6%
corrected, 0.48 s median, reproducing the errors section 10 records for that model. The
built-in recogniser cannot be scored this way. A bare executable has no
`NSSpeechRecognitionUsageDescription`, and macOS answers a request without one by killing the
process, which is how the first bench run ended. The engine now refuses to ask in that case,
so the other engines are still compared.

---

## 23. Xcode installed: what it changed

2026-12-16. Xcode 27.3 (27C47) from the App Store, made the active developer directory with
`xcode-select`, Swift 6.4.4, on macOS 27.3. Everything before this section was measured on
the Command Line Tools 27.2 alone, with Swift 6.4.2.

| | Command Line Tools 27.2 | Xcode 27.3 |
|---|---|---|
| `swift build` with no environment set | the manifest fails to link (section 1) | succeeds |
| `@State` in a three-line probe | `plugin for module 'SwiftUIMacros' not found` (section 15) | compiles |
| plain `swift test`, incremental | intermittently loses the testing macro plugin | passed 4 runs of 4 |
| `swift format lint --strict` over the tree | clean, 6.4.2 | clean, 6.4.4 |

The four test runs were: untouched after a build, after touching a source file, after
touching a test file, and untouched again. Four is not many for a fault that was
intermittent, so `Scripts/test.sh` keeps its explicit `-plugin-path` for the layout where the
fault was seen. Under Xcode the directory that script looks for does not exist, because the
plugin lives inside the toolchain, so there it has always fallen through to plain `swift
test`. That is also what the CI runner has been doing since the first green run.

So the `SWIFTPM_CUSTOM_LIBS_DIR` mirror, `Scripts/env.sh`, `Scripts/bootstrap-toolchain.sh`
and the one-off `Scripts/adopt-xcode.sh` are deleted.

Two things about the switch itself that cost time:

- Between selecting Xcode and accepting its licence, nothing that goes through the developer
  shims runs. That includes `git`, not only `swift`: every call prints `You have not agreed
  to the Xcode license agreements` and exits. Accepting it needs an administrator password.
- Xcode 27.3 with only the macOS platform is 3.8 GB on disk. The adoption script had warned
  of roughly 40 GB, which was a guess and was wrong by an order of magnitude.

---

## 24. Engines on a real voice

2026-12-16. The first measurements in this file made on a person rather than on synthesised
speech: 25 sentences read once by one speaker of Taiwan Mandarin, about a third of them with
English technical terms mixed in, 157 seconds and 506 scored characters in all, recorded with
`sayingtype bench-record`. M4 Pro, 64 GB, macOS 27.3. "Corrected" is after the speaker's own
dictionary and the writing rules. The recordings and the dictionary are that person's and are
not in the repository.

One reading of 25 sentences resolves little. A point is five characters, and the same
configuration run twice with a different prompt moved by two points, so differences under
about two points here are not findings.

### The floor is the reader, not the engine

Taking the best engine on each sentence still leaves 55 of 506 characters wrong, 10.9%. Three
sentences in which the speaker restarted or repeated a phrase account for 27 of those, and
every engine wrote the repetition down. Most of the rest are words added, dropped or changed
in the reading, and a few are errors all the engines share, such as an English product name
heard as a commoner English word. So the figures below overstate every engine's error by up
to eleven points, equally, and the gaps between engines mean more than the levels do. The
fix belongs in the recordings: a sentence file should say what was said.

Section 22's words came back as predicted. Whisper's output had 沉默, 干擾, 了解 and 公布
rewritten as 沈默, 乾擾, 瞭解 and 公佈; Qwen3-ASR's had three of the four, 干擾 surviving.

### What else is on the machine

Run from Python packages and model files already present, with nothing downloaded and
nothing added to the repository, then scored with this project's own `CharacterErrorRate`
and pipeline so the numbers are comparable with `sayingtype bench`.

| engine | recognised | corrected | exact | median |
|---|---|---|---|---|
| Whisper large-v3-turbo, MLX, 16-bit float | 17.0% | 16.4% | 3/25 | 0.42 s |
| the same, 30 dictionary terms as a prompt | 37.4% | 37.2% | 3/25 | 0.45 s |
| Qwen3-ASR 1.7B, MLX, 8-bit | 17.2% | 16.4% | 6/25 | 0.24 s |
| the same, 30 dictionary terms as context | 17.4% | 17.4% | 6/25 | 0.30 s |
| FireRedASR2-AED, MLX | 19.4% | 19.2% | 3/25 | 0.61 s |
| SeACo Paraformer, PyTorch on CPU | 23.9% | 23.9% | 0/25 | 0.85 s |
| SenseVoice small, PyTorch on CPU | 25.3% | 24.5% | 3/25 | 0.63 s |

Two engines lead and they fail differently. Qwen3-ASR punctuates by itself, is nearly twice
as fast and gets twice as many sentences exactly right. On a personal name it came close
enough for the dictionary to finish the job, where Whisper wrote unrelated words. Whisper
kept `function` and `repo` where Qwen3-ASR wrote 方旋 and `report`. Qwen3-ASR takes its
vocabulary as context for 0.06 s; Whisper pays for a prompt token by token.

The 37% is one sentence. With the prompt, at temperature zero, the MLX decoder wrote one
character of a name and then repeated the next about a hundred times. Leaving that sentence
out, the prompt improved five sentences and worsened three.

### WhisperKit, which is what the app runs

| model | prompt | recognised | corrected | exact | median | slowest |
|---|---|---|---|---|---|---|
| large-v3-v20240930, 1.5 GB | style example | 16.4% | 15.8% | 2/25 | 0.83 s | 0.95 s |
| the same | style example, 5 terms | 16.4% | 16.2% | 2/25 | 1.08 s | 1.18 s |
| the same | style example, 10 terms | 16.2% | 16.0% | 2/25 | 1.31 s | 1.42 s |
| the same | style example, 30 terms | 18.8% | 18.2% | 2/25 | 1.58 s | 1.65 s |
| the same | none | 17.4% | 17.0% | 3/25 | 0.66 s | 0.83 s |
| large-v3-v20240930_626MB | style example | 18.2% | 17.8% | 4/25 | 1.06 s | 1.18 s |
| small, 477 MB | style example | 28.3% | 27.1% | 3/25 | 0.58 s | 2.02 s |
| large-v3_947MB | 30 terms | 21.5% | 21.1% | 2/25 | 7.15 s | 7.44 s |
| base, 146 MB | 30 terms | 64.6% | 64.6% | 0/25 | 0.42 s | 0.68 s |

`large-v3-v20240930` is OpenAI's large-v3-turbo; WhisperKit's own `_turbo` suffix means
something else. The last two rows were measured earlier the same day, before the changes
below, on the Neural Engine. The 626 MB row was measured with the first-token threshold off.

**The default model is now `large-v3-v20240930`.** `small` was the default on the strength of
section 12, which was synthesised speech. On a voice it is eleven points worse for a quarter
of a second saved, about five of those points being two sentences its silence gate swallows,
described below. The full large-v3 is no more accurate than turbo and nine times slower:
its decoder has 32 layers to turbo's 4, and a prompt token goes through all of them. The
quantised turbo is slower than the unquantised one, not faster.

**Vocabulary in the prompt costs a quarter of a second for five terms, three quarters for
thirty, and bought nothing here.** Five, ten or thirty of the most-misheard terms left the
error rate where it was or worse, and thirty nearly doubled the wait. Section 12 found the
opposite, and both hold: there the dictionary was small enough to send whole, so every term
spoken was in the prompt, and it cost 0.08 s.
A personal dictionary of several hundred terms sends the thirty that are misheard most often,
which are rarely the ones in the next sentence. On the synthesised acceptance recording the
default model still hears 卡繆 as 卡妙 without the terms and correctly with five of them. So
the budget is now each engine's to state, `TranscriptionEngine.vocabularyTokenBudget`, and
WhisperKit's is zero; `--vocabulary-tokens` overrides it. Which terms to send, given what is
on screen, is the Context Engine's real job and is not built.

**A one-sentence style example makes the model punctuate.** The bench prints the sentences an
engine got wrong. With no prompt the default model ended none of its 22 with a full stop and
wrote no commas. With `以下是一段繁體中文的口述，包含標點符號。` before the audio it ended all
23 with 。 and put commas at the pauses, for 0.17 s. Where a speaker paused is in the audio
and not in the text, so no later layer can put this back.

### Empty output, and what silence comes back as

Section 12 recorded a quantised turbo model returning nothing whenever a prompt was supplied,
and the conclusion drawn was that the model was at fault. That model was not retested. What
was found today, on the unquantised one, is a mechanism that produces exactly that symptom.
WhisperKit abandons a decode at the first token when that token's log probability is under
-1.5, expecting a retry at a higher temperature to produce the text. Section 21 turned the
retries off, so abandoning is all that happens. A prompt lowers the first token's
probability, and with a one-sentence prompt one real sentence in 25 crossed the line and came
back empty. With the threshold removed it came back whole.

Turning the threshold off fixes that and breaks something worse. It is also the only thing
that makes silence return nothing: the no-speech probability WhisperKit reports was 0.000 for
every recording here, spoken or not. With it off, three seconds of digital silence came back
as `请不吝点赞 订阅 转发 打赏支持明镜与点点栏目`, and two seconds of room tone, cut from the
pauses in the same recordings, as `谢谢大家`.

The first token's log probability, lowest to highest, with the threshold off:

| | 25 spoken sentences | 6 recordings with nothing said |
|---|---|---|
| large-v3-v20240930, style example | -1.56 to -0.03 | -4.15 to -2.56 |
| large-v3-v20240930, no prompt | lowest -1.44 | -3.37 to -2.26 |
| small, style example | -2.24 to -0.07 | -2.76 to -1.81 |
| small, no prompt | lowest -2.62 | -2.84 to -2.18 |

The six are digital silence, white noise, a 120 Hz hum, and two, five and ten seconds of the
room tone. For the default model there is a gap and -1.5 is not in it. For `small` there is
no gap.

What was done: the threshold stays, as the silence gate. For the default model it is -2.0,
which lost no sentence and invented nothing on any of the six, with or without the prompt.
Other models keep -1.5; `small` loses two sentences in 25 to it and would otherwise type
`(字幕製作:…)` over room tone. And a recording that comes back empty with a prompt is decoded
once more without one, at -1.5, so that speech a prompt cost is recovered, without its
punctuation. With the default model at -2.0 that second attempt was never needed on these
recordings.

Not measured: a cough, a keyboard, a second voice across the room, another microphone or
another speaker. The gate was set on one voice and may sit in the wrong place for the next.

### A recording under a second came back as nothing

Reported by the first person to try the app, who said "一二三" into it and got no text.
WhisperKit leaves the last second of a clip undecoded (`windowClipTime`), so that a long
recording does not end in an invented sentence. A clip shorter than that margin is therefore
never decoded at all, and the result is empty with nothing to say why.

Synthesised with the system voice, default model:

| said | length | before | after padding to 2 s |
|---|---|---|---|
| 一二三 | 0.94 s | nothing | `123。` |
| 測試 | 0.77 s | nothing | `測試。` |
| 喂喂 | 0.72 s | nothing | `喂喂，。` |
| 你好 | 0.69 s | nothing | `你好。` |
| 測試一二三 | 1.40 s | `測試123。` | `測試123。` |

The engine now lengthens anything under two seconds with trailing silence. Whisper pads
every clip to thirty seconds with silence before it listens, so the model is shown the same
thing as before; only WhisperKit's bookkeeping changes. All six recordings with nothing said
in them, and a 0.3 s burst of noise, still return nothing afterwards, for both models.

A test phrase is the first thing anybody says to a dictation tool, and short answers such as
好 and 對 are ordinary dictation. None of the fixtures was shorter than six seconds, which
is why this was never seen.

### Where the model runs, and where it is kept

Default model, median seconds a sentence, with the first-token threshold as it was:

| encoder | decoder | no prompt | 30 terms |
|---|---|---|---|
| Neural Engine | Neural Engine (WhisperKit's default) | 0.82 | 1.73 |
| GPU | Neural Engine | 0.65 | 1.54 |
| GPU | GPU | 0.67 | 1.88 |
| Neural Engine | GPU | 0.90 | 2.11 |

The encoder now runs on the GPU. One machine was measured.

Models are kept in `~/Library/Application Support/SayingType/models` rather than the
library's `~/Documents/huggingface`. A model fetched there earlier could not be loaded at
all from a terminal: `Could not remove corrupted metadata file`, on a file the process could
neither read nor delete, because macOS grants access to Documents per program. That model was
the default.

And a model already on disk is loaded without asking the hub for its file list first, which
WhisperKit does whenever it is allowed to download. The app had been opening a connection on
every launch, and could not start offline. Loading the default model from disk takes 0.7 s.

### Not done

- Qwen3-ASR is as accurate as the best Whisper here, twice as fast, punctuates and takes
  vocabulary almost free. Running it in the app needs MLX for Swift, which is a dependency
  and so a decision, not an implementation detail.
- The built-in recogniser is still unscored, for the reason section 22 gives.
- Nothing here transcribes while the person is still speaking.

## 25. Qwen3-ASR as a second engine, in Swift

2026-12-16. Section 24 ended on Qwen3-ASR being as accurate as the best Whisper and twice as
fast, measured from Python. This is the same model run from this project's own code:
`Qwen3ASREngine`, written against mlx-swift 0.33.1, with the tokenizer, the audio features,
both networks and the download in the target. Same machine and the same 25 recordings.

The model is `mlx-community/Qwen3-ASR-1.7B-8bit`, 2.46 GB, fetched from a fixed commit. Its
audio encoder is unquantised 16-bit float and its language model is 8-bit.

### It computes what the reference computes

The reference is mlx-audio's Python implementation, run on the same files. It was read for
what the model is and was not copied from.

| stage | compared on | result |
|---|---|---|
| tokenizer | 336 strings, 6,573 tokens | 335 identical |
| tokenizer | 658 dictionary terms and aliases, 4,832 tokens | all identical |
| prompt | three whole prompts | identical |
| audio features | five recordings | largest difference 1.7e-4 |
| encoder output | five recordings | largest difference 1.2e-6, on values up to 0.15 |
| text written | five recordings | the same tokens, every one |

The one string in 336 is deliberate. Text that spells out one of the model's own markers,
`<|im_end|>` say, is encoded here as ordinary characters, so nothing a person dictates or
keeps in a dictionary can end the prompt early. The reference turns it into the marker.

The five recordings are two short phrases, the two synthesised fixtures, and one of 13.4 s,
which matters because the encoder attends within windows of eight seconds and a short
recording never crosses one.

### On the 25 recordings

Release build, through `sayingtype bench`, both engines in the same run:

| engine | recognised | corrected | exact | median | slowest | load |
|---|---|---|---|---|---|---|
| Qwen3-ASR 1.7B, 8-bit, no vocabulary | 17.2% | 16.4% | 6/25 | 0.23 s | 0.35 s | 0.5 s |
| WhisperKit large-v3-v20240930, style example | 16.4% | 15.8% | 2/25 | 0.87 s | 0.97 s | 0.7 s |

The Qwen3-ASR figures are the ones Python gave in section 24, to the decimal, which is the
agreement above seen from the other end. The accuracy gap is three characters in 506 and is
not a finding. The speed is: a sentence comes back in a quarter of the time, 26 times faster
than it was spoken.

An unoptimised build is three times slower, 0.77 s a sentence, because MLX's own C++ is
compiled without optimisation too. `Scripts/make-app.sh` now builds for release unless told
otherwise.

Where the time goes, for a six-second sentence: 33 ms in the encoder, about 100 ms to the
first token, then 9.0 ms a token. It was 10.5 ms until each step was scheduled before the
previous token had been read back, so the GPU is never waiting for the CPU to look.

### Vocabulary is cheap here and still bought nothing

The personal dictionary's most-misheard terms, placed in the system prompt:

| terms | recognised | corrected | exact | median |
|---|---|---|---|---|
| 0 | 17.2% | 16.4% | 6/25 | 0.23 s |
| 5 | 17.4% | 17.4% | 6/25 | 0.25 s |
| 10 | 16.8% | 16.8% | 7/25 | 0.27 s |
| 20 | 16.8% | 16.8% | 7/25 | 0.29 s |
| 30 | 16.8% | 16.8% | 7/25 | 0.30 s |
| 60 | 16.8% | 16.8% | 7/25 | 0.37 s |
| 150 | 16.8% | 16.8% | 6/25 | 0.58 s |

Thirty terms cost 0.07 s, against Whisper's three quarters of a second. But the words that
came out differently from row to row were not terms from the list, and the rows are at most
five characters apart in 506, a single point, which is less than section 24 saw the same
configuration move between two runs. So this engine's
`vocabularyTokenBudget` is zero as well, for a different reason from WhisperKit's: not that
terms are expensive, but that there is no evidence they help and there is a way they hurt,
which is next. `--vocabulary-tokens` overrides it. The question is open, not closed. It
needs recordings in which the terms are actually said.

### Silence, and a recited dictionary

The prompt this model was trained with ends `language Chinese<asr_text>`, and a caller who
knows the language supplies it. Given silence or noise and that prompt, the model wrote
`嗯。`, `天。` or `行。`. Given the same and thirty terms in the system prompt, it wrote out
the terms. A dictation tool that types a person's whole dictionary into their
document when they press the key by accident is not usable.

Left to name the language itself, the model writes `language None` when it hears no speech.
So the engine stops the prompt after `language`, reads the probability of ` None`, and only
then supplies the language. Log probability of ` None`:

| | no vocabulary | 30 terms |
|---|---|---|
| 7 recordings with nothing said | -0.02 or higher | -0.02 or higher |
| 7 short synthesised phrases | -15.4 to -7.6 | -8.4 to -1.6 |
| the 25 recordings | -25.0 to -17.1 | -23.0 to -13.6 |

The seven with nothing said are digital silence, white noise, a 120 Hz hum, a 0.3 s burst,
and three lengths of room tone. The line is drawn at a probability of one half, a log of
-0.69, and the gap around it is wide. All seven return nothing; none of the 32 spoken
recordings is taken for silence. Vocabulary narrows the gap for short phrases, from -7.6 to
-1.6 at the nearest, which is the way terms can hurt.

It costs no time. Attention in this model only looks backwards, so the prompt is read once
with the language already appended, and the verdict is taken from the position before it.

As a second guard, a transcript that begins with the first three terms of the vocabulary it
was given is discarded (`ContextEngine.isRecital`). On these recordings it never fired.

The short phrases of section 24 come back as `一二三。`, `测试。` and `你好。`. Recordings
under a second are lengthened with silence to one second, as WhisperKit's are to two.

### Long recordings

The encoder has no length limit but the thing writing the transcript is a language model,
and the longer it writes, the more it goes by what it has written. Two alternating sentences
were synthesised eleven times each, 152.8 s, and decoded in stretches cut at the quietest
moment before a limit (`AudioSplitting`):

| longest stretch | stretches | each sentence written | whole run |
|---|---|---|---|
| 120 s | 2 | 11 and 12 | 8.5 s |
| 60 s | 3 | 11 and 11 | 7.6 s |
| 30 s | 6 | 11 and 11 | 7.4 s |

The twelfth came at the end of the first stretch, where the audio had run out. The limit is
60 s. The time includes half a second of loading the model.

Memory needed attention. Each token written allocates the model's memory of the text anew,
one size larger, and MLX keeps freed buffers for reuse without limit by default:

| | MLX's default | reuse capped at 128 MB |
|---|---|---|
| the 152.8 s file in 120 s stretches, peak | 33 GB | 4.2 GB |
| the same in 60 s stretches, peak | 18 GB | 4.4 GB |
| one dictated sentence, peak | 4.9 GB | 3.6 GB |

The cap costs no speed. 2.5 GB of every figure is the model.

### The download

The model's five files are fetched one at a time over HTTPS from a fixed commit, each
checked against a size and a SHA-256 recorded in the source, and only then moved into place.
A file that fails either check is deleted and the model is not loaded. This is the only time
the engine uses the network, and what it sends is five GET requests naming the app.

The tests for this found a bug before any download was attempted: the hashing loop treated
the end of the file as a failure to read it, so every download would have been refused as
not the expected file. `FileHandle.read(upToCount:)` returns nil at the end, not empty data.

Run once for real, into an empty folder: 2.46 GB in 169 s on a home connection, every file
accepted, the model loaded from the result and the acceptance recording transcribed with
it. The five files were byte for byte the ones the Python packages had fetched.

### Not done

- Other voices, other microphones, a cough, a keyboard. The silence verdict was set on one
  person and on synthesised noise.
- The smaller model, 0.6B, and 4-bit weights. Only one variant is in the catalogue.
- The download shows no progress in the app, and has no way to resume a partial file.
- Whether vocabulary helps when the terms are in the sentences. See above.
- Decoding while the person is still speaking.

## 26. The words while they are said

2026-12-18. Until now nothing appeared until the key was released. `LivePreview` shows the
text so far in the indicator while the person is still speaking, by asking the engine again
and again for the text of everything recorded up to that moment. What is typed at the
cursor is unchanged: one recognition of the whole recording, after release.

Measured with `sayingtype live`, which reveals a recording to the engine at the speed it
was spoken and prints each change to the preview against how much had been said by then.
Release builds, same machine as section 24. "Behind" is the time from a moment in the
recording to the text that includes it being on screen.

### Qwen3-ASR

| recording | previews | first words | typically behind | at worst | wait after release |
|---|---|---|---|---|---|
| acceptance sentence, synthesised, 6.7 s | 17 to 19 | 0.68 s | 0.24 s | 0.38 to 0.46 s | 0.38 s |
| two sentences, synthesised, 13.4 s | 31 | 0.68 s | 0.29 s | 0.62 s | 0.65 s |
| a person, 6.3 s | 17 | 0.94 s | 0.17 s | 0.31 s | 0.31 s |
| a person, 6.0 s | 14 | 0.99 s | 0.19 s | 0.28 s | 0.29 s |
| a person, 9.3 s | 23 | 0.94 s | 0.21 s | 0.30 s | 0.29 s |

The first row is four runs. The preview changes about three times a second.

**It falls behind as the sentence grows**, because every attempt starts from the beginning:
0.12 s behind at half a second in, 0.38 s at six seconds, about 0.05 s more for every
second spoken. So past ten seconds the beginning is decoded one last time, up to the
quietest moment that leaves three seconds open, and kept. In the 13.4 s recording that
happened at 10.3 s: that one update was 0.62 s behind, having cost two decodes, and the next
was 0.24 s behind.

**The preview does not lengthen the wait after release. It shortens it.**

| engine | without the preview | with it |
|---|---|---|
| Qwen3-ASR, acceptance sentence | 0.44, 0.45, 0.45 s | 0.38, 0.39, 0.38 s |
| WhisperKit large-v3-v20240930, the same | 1.26, 1.32 s | 0.97 s |

Two things had to be true for that. The attempt in hand when the key is released must get
out of the way: Qwen3-ASR now looks for cancellation before every token, a hundredth of a
second apart, and WhisperKit already did. And the likely reason it is an improvement and
not merely no worse is that without the preview the model has sat idle for the length of
the recording. `sayingtype bench` never showed this, because it decodes one sentence
straight after another; 0.45 s, not section 25's 0.23 s, is nearer what a person waited.
That sentence is also longer than the bench's median.

### WhisperKit

Whisper listens to thirty seconds however little was said, so an attempt takes most of a
second whatever its length. Six previews in 6.7 s, the first words at 1.5 s, each about a
second behind. Slow, and still sooner than after release, so it is offered.

### What is shown

The preview goes through the same dictionary and rules as the final text, so a title has
its 《》 while it is still being said and does not change at release.

An engine that punctuates ends whatever it is given with a full stop. Every preview of an
unfinished sentence therefore ended in one that the next preview took away: `我昨天。`,
`我昨天賭。`, `我昨天賭奧。`. The closing full stop is not shown. A question mark is.

Early words change as more is heard, 賭 becoming 讀 two seconds later. That is the engine
changing its mind, and it is shown as it happens.

### Not done

- Dictating into the app with it. Everything above is a file played back; the panel was
  drawn off screen and looked at, not seen over a real application.
- The built-in recogniser. It does not offer previews, because it was not measured.
- Starting each attempt from the text the last two agreed on, which would stop the delay
  growing with the sentence. The model can be made to: it is a language model continuing a
  prompt. Not built.
- What it costs in power to keep the GPU working while the key is down.

## 27. A microphone that changes as it is started

2026-12-18. The report was that the indicator said 引擎無法使用, the engine cannot be used,
on every press. The model was loaded and the process had not crashed. The app writes
nothing to the log, so what follows is from Core Audio's own entries for the process.

### What happened

Bluetooth headphones were the system's output and its input. The first press after launch:

| after the call began | what the log shows |
|---|---|
| 0.6 s | the default-device aggregate is begun: default output and default input are both the headphones |
| 8.1 s | the aggregate is built. Input format 1 channel, 48000 Hz |
| 11.4 s | `SetBluetoothAudioFormatAndWait: Waiting for format change timed out` |
| 15.4 s | a converter from 48000 Hz to 16000 Hz is made: ours, from the format just read |
| 17.3 s | the device's format becomes 1 channel, 24000 Hz, in and out |
| 19.2 s | `Error, formats don't match! Input HW format: 1 ch, 24000 Hz, tap format: 1 ch, 48000 Hz`, `could not initialize, error = -10868` |

Starting the headphones as a microphone is what moves them from their music mode to their
call mode, and the two have different sample rates. The recorder read the format, asked the
engine for a tap in exactly that format, and started; by the time the engine initialised,
the format read was no longer the device's. One call, on the main thread, 19 seconds.

Then the second fault, which is the one that was reported. The app stored the failure as
`.failed`, the state meant for a model that will not load, and nothing but loading a model
ever leaves that state. Every later press answered with it, for the twenty-eight minutes until
the app was replaced.

Thirteen minutes after the failure the headphones went away, and the default input changed
three times in four seconds: another device at 48000 Hz, the headphones at 24000 Hz, the
first again. Nothing was recording, so nothing was lost. Something could have been.

### What changed

- A recording that will not start is said in the indicator, 麥克風沒有啟動，請再按一次,
  and forgotten. The next press tries again.
- The tap asks for no format. Each buffer says what it is, and a buffer in a format other
  than the expected one gets a converter of its own.
- A start that fails is tried once more at once, with a new engine. At 19.2 s above the
  hardware format had already settled, which is what a second attempt would have read.
- Every recording has a new engine (`MicrophoneRun`). Nothing about an earlier device is
  kept.
- A device that changes during a recording is followed. The engine's
  configuration-change notification arrives on the engine's own queue, where stopping or
  releasing the engine can wait on itself, so it is only passed on; another queue stops the
  old engine, opens a new one, up to ten times 0.2 s apart, and what was already heard is
  kept.
- The recorder logs when a recording starts, how long that took and at what format, and
  every failure, under the subsystem `dev.sayingtype.SayingType`. The app logs why it
  entered `.failed`. Never what was said.

### Measured

Opening the microphone five times for 0.8 s each, on a display's USB microphone at
48000 Hz, from a small program built from the same source files. Time for `start()` to
return:

| | first | the other four |
|---|---|---|
| one engine kept, as before | 0.77 s | 0.54 to 0.55 s |
| a new engine each time, format given | 0.80 to 0.82 s | 0.62 to 0.63 s |
| a new engine each time, no format given | 0.74 s | 0.61 s |

0.79 s was captured each time and no frame was dropped. A new engine costs 0.06 to 0.08 s.
More to the point, **the microphone takes over half a second to open on this device
whatever is done**, on top of the half second the key is held. The indicator is shown once
the device is running, which puts it about 1.1 s after the key goes down. That is from the
order of the code and these timings, not timed in the app.

### Tested

`AudioRecorder` is written against a small protocol and not against `AVAudioEngine`, so 13
tests drive it with a scripted device: one that fails to open once or always, changes
while recording, changes three times, goes on talking after it was replaced, or is not
ready for several attempts. Four of the conditions in the code were removed in turn, and
each time a test failed: listening to a replaced device's news, keeping a replaced device's
audio, letting a retry outlive its recording, letting it outlive the stop.

### Not done

- **The case that failed has not been repeated.** No Bluetooth headphones were connected
  when this was written. The logic is tested with a scripted device and the real path with
  a USB microphone that does not change. The first dictation with headphones on is the
  test.
- The wait itself. 8 s to build the aggregate and 3 s for a format change that timed out
  are inside Apple's code, and are still spent on the main thread, where nothing is drawn
  meanwhile. Backlog 18c.
- Choosing which microphone to use. A display's microphone would have avoided all of it and
  left the headphones in their music mode. Backlog 18b.
- A retry of a failed start is immediate and single. Whether headphones need longer was
  not measured.

## 28. The interface in SwiftUI, and a microphone that stays put

2026-12-18. Step 4 of the plan: the indicator, the result panel and a settings window, in
SwiftUI. With it, the choice of microphone that section 27 left open.

### A chosen microphone is read without `AVAudioEngine`

Section 27 found the 19 seconds inside the aggregate device `AVAudioEngine` builds from the
system's default output and input, with Bluetooth headphones as both. The plan was to point
the engine's input unit at another device. That leaves the aggregate being built: it is
made when the input node is first touched, before any device can be named.

So a chosen device is not given to the engine at all. `DeviceRun` asks Core Audio for the
device's own input stream, registers an IOProc on it, and resamples what arrives with the
same `AudioResampler`. The system's default devices are not involved.

Opening the microphone five times for 0.8 s each, same display microphone and same small
program as section 27, both ways in one run:

| | time for `start()` to return | captured | dropped |
|---|---|---|---|
| through `AVAudioEngine`, following the system | 0.60 to 0.68 s | 0.79 s | 0 |
| straight from the device | 0.47 s, all five within 4 ms | 0.81 s | 0 |

The unified log for the same run has Core Audio creating a `DefaultDeviceAggregate` for
each engine run and none for the direct ones. That absence is the point, more than the
0.15 s: nothing here wakes headphones or changes their mode.

The choice is kept by the device's UID, with its name beside it so that a device that is
not connected can still be named in the settings. Missing, it falls back to the system's
input for that recording and is looked for again at the next. If the chosen device will
not open, the same fallback, and the log says which happened. A device that changes its
format or goes away mid-recording reports it the way the engine does, and `AudioRecorder`
follows it as in section 27; it asks for the chosen device again each time.

### A panel that was in the right place and had no size

The first version sized each panel from its hosting view's `fittingSize`. Every screen had
been drawn to a PNG by then and looked right. Shown in the real panel:

| asked of | indicator with words | notice | result |
|---|---|---|---|
| the hosting view, `fittingSize` | 0 × 0 | 0 × 0 | 0 × 0 |
| the hosting view, `intrinsicContentSize` | none | none | none |
| `NSHostingController.sizeThatFits` | 440 × 67 | 280 × 44 | 420 × 122 |

The panel's hosting view is told to install no sizing constraints, because left to itself
it also tries to size the window. `fittingSize` is worked out from constraints, so with
none it is zero. The drawings were made by a different hosting view with the default
options, which is why they were right. The panel now asks SwiftUI through a hosting
controller kept for the purpose.

It was found by the test described next, a minute after the build with the fault had been
installed. Had it not been, the first press of the key would have shown nothing at all.

### Tested

Without anything on screen, in every run: what `AppSettings` saves and restores and that
each change is announced once (8 tests); the indicator's widths, the size a panel is
given, the height of the level bars; what a result says for each outcome and how long it
stays (8 tests). The recorder asks for the chosen device at the start and again after a
change, and goes back to following the system when the choice is cleared; the choice
resolves to a device, to the system, or to a named missing device (5 tests).

Drawn to PNG when `SAYINGTYPE_SNAPSHOTS` names a folder: the indicator in nine states,
the result in four, the settings window untroubled and with everything wrong at once,
light and dark. Twenty-nine pictures. Looked at: the indicator in both appearances, the
result in dark, the settings in light.

On the real screen when `SAYINGTYPE_ONSCREEN` is set, each panel for about a second:

- it is visible, as wide as its content, centred, 120 points above the bottom of the
  screen the pointer is on;
- the test process has no key window and is not active, and **the application that was in
  front is still in front**;
- the result panel is gone within 1.8 s of a result that reached the cursor.

In the running app: opened a second time, it shows one window of 520 × 748 points, which
is the settings window with its title bar. The log has no fault and there is no crash
report. With the choice set to the display's microphone, the app was not asked to record:
that needs the key.

### Not done

- **Nobody has seen it.** Sizes and positions are measured and drawings were looked at.
  What the panels look like over a real window, with the blur behind them, was not: the
  context the tests run in may not photograph the screen (`screencapture` answered `could
  not create image from window`).
- No button in the result panel has been clicked. It never becomes the key window, so its
  hosting view accepts the first click; that is the reasoning, and it is untested.
- The pointer resting on the result panel holding it open, likewise.
- Dictation through the chosen microphone in the app, and the case all of this is for:
  Bluetooth headphones on, display microphone chosen.
- `start()` is still called on the main thread (backlog 18c). On the direct path it waits
  for the first buffer, 0.47 s here and at most 2 s before it gives up.
- The settings offer a fixed list of shortcuts, and a model that is downloading says so
  without saying how far it has got (backlog 34a, 12).
- At two of four launches today, one of them before any of this was written, AppKit logged
  `It's not legal to call -layoutSubtreeIfNeeded on a view which is already being laid
  out`, once, 11 ms after an update to the status item's scene. It did not happen under
  the debugger, nor in a twenty-line program with only a status item and a menu. Nothing
  visibly follows from it. Noted in case it stops being harmless.

## 29. A microphone opened elsewhere, four white corners, and a paste that asks nobody

2026-12-19. Step 5 (backlog 18c), and two things reported by the person using the app on
its first day: "all four corners of the panel have a white edge", and "some windows
cannot tell where the cursor is". A third fault was found in a photograph taken for the
first.

### The key is answered before the microphone is

The app's own log for the afternoon: seven recordings, `start()` taking 460 to 488 ms each
time, all of it on the main thread. For that half second nothing was drawn and no key was
heard. The hold is understood at 0.5 s; the indicator appeared at about 1.0 s.

`AudioRecorder` now has `begin` and `finish` beside `start` and `stop`. They do the same
two things on a serial queue of the recorder's own and say when they are done. The
controller shows the indicator at once, in a look of its own (grey bars, 麥克風啟動中…),
and changes it to the listening look when the recorder answers. On the display's
microphone, three rounds in a test process:

| | returned to the caller in | done after |
|---|---|---|
| `begin` | 0.01 to 0.02 ms | 55 to 117 ms |
| `finish` | 0.02 to 0.08 ms | 10 to 18 ms |

The 55 to 117 ms is not the 0.47 s of section 28 and of the afternoon's log, on the same
device. Not explained. A device another program already has running would open this
quickly, and that was not checked.

Because the two are done in the order asked, the cases that needed thought need no code:

- let go before the microphone opened: it is opened, closed at once, and has nothing in
  it. The app says nothing if the key was merely brushed, and 麥克風還沒啟動，沒有錄到 if it
  was held for more than a second;
- pressed again straight after that: the second recording waits for the first to be
  closed, and the answer to the first is not taken for the answer to the second (the
  controller counts them);
- a microphone that will not open: said for 2.5 s and forgotten, as before.

Five tests, with a scripted device whose opening waits until it is told to proceed.
Choosing a microphone used to wait on the lock that is held while a device opens; it has
its own now, and a test that would hang otherwise.

**What this does not do is make the microphone any quicker.** The half second is the
device starting. It used to be hidden behind a frozen screen; now it is on screen as grey
bars. Someone who begins to speak at the first sight of the panel, and not when the bars
turn red, loses the start of the sentence, where before the panel only appeared once
sound was arriving. Whether that happens to a person has not been observed. The way to
remove the wait is to start opening the microphone when the key goes down and not when
the hold is recognised, at the cost of the microphone light coming on for every use of
right Command as a shortcut. Not done, and not to be done without asking.

Not tested: any of this with a key. The controller's path is not under test, and no key
press is made from the context this was written in.

### Four white corners

Nothing drawn off screen showed them, and neither did the real panel the first time it
appeared. They came after the panel had changed size, which in the app is every
recording that shows words: a narrow notice, then the wide panel.

Photographed over a white page, a point and a half inside a bottom corner of the window's
rectangle, which is outside its rounded shape:

| | that pixel | the page just outside the window |
|---|---|---|
| corner radius on the layer, first appearance | shadowed | shadowed |
| corner radius on the layer, after a change of size | 255, 254, 255 | 234 |
| mask image on the content view, after a change of size | 235 | 241 |

Rounding the background's layer rounds what is drawn. The window stays a rectangle as far
as the system knows, and once the panel had been resized the system drew the shadow for
that rectangle: none inside it, so each corner showed the page with no shadow on it, a
white notch against the grey around it. `NSVisualEffectView.maskImage`, on the view that
is the window's content, is what changes the window's shape. The mask is 2 × 1.6 radii
and a point across, with the middle marked to stretch.

`OnScreenTests` has a test for it. Run against the layer's corner radius it fails at both
bottom corners; with the mask it passes.

**How the photograph is taken**, since section 28 said it could not be: `screencapture`
is another program and needs Screen Recording. `CGWindowListCreateImage` gives a process
its own windows without it. It is marked unavailable to new code, so the test looks it up
by name, and takes no picture the day it is gone. A white window of the test's own is put
behind the panel first, so that everything in the picture is the test's whatever is open
on the machine.

### A panel 22 points too short

The first real photograph of the recording panel had the status line against the top edge.

| words in the panel | height SwiftUI asks for |
|---|---|
| none yet | 67 |
| one word | 89 |
| two lines | 91 |

The words are given two lines "reserving space", and text with nothing in it reserves 14
points where one word reserves 36. The panel is sized once, when the recording starts and
there are no words, and only redrawn after that. So every sentence was shown in a panel
22 points too short: the content, centred, lost 11 points off the top and the second line
of a long sentence was cut through the middle. Section 28's table has the 440 × 67 and
took it for right.

The room for words is a stated 40 points now, and the panel is 93 points with none, one
line or two. A test holds it to that.

### "Some windows cannot tell where the cursor is"

Twenty applications were open. Each was asked which of its elements has keyboard focus,
reading the role and nothing else:

| it answered | applications | what was done | what is done now |
|---|---|---|---|
| a text area that can be written into | 2 | written, read back | the same |
| a text area that cannot (a terminal) | 1 | pasted | the same |
| some other element that names no subrole: a list, an outline, a heading | 4 | refused as possibly a password field | pasted |
| some other element with a subrole: a window, a group | 4 | pasted | the same |
| that there is none | 8 | "no field has keyboard focus", clipboard only | pasted |
| nothing, in half a second | 1 | the same | pasted |

Six of the eight that name no element carry the Electron framework: note-taking, code
editors, chat and assistant apps. They build no accessibility tree until a screen reader
asks for one. So for the applications a person most often writes in, the sentence was
left on the clipboard and the paste that would have put it at the cursor was never sent.
One chat application that is not Electron answered with a list at one moment and a button
at another while its message box was in use, and was refused as "an element that will not
say what it is".

Command-V goes where the keyboard goes whether or not anything can be asked about the
place, so pasting no longer waits to be told. `TextInserter.plan` decides from what is
known, which may be nothing, and it is tested as a value (9 tests):

- a field that says it is a secure field: refused;
- the system's secure input on, and no field that says it is ordinary text: refused. This
  is the only sign of a password in an application that describes nothing;
- anything whose selected text can be set: written, read back, pasted if nothing arrived;
- otherwise: pasted.

A paste is sent and not seen to arrive, so the panel says 已貼上 for it and keeps 已輸入 for
a write that was read back. The log has a line for every insertion: the method, the
application's identifier and the role of the element. Never the text.

`SAYINGTYPE_FOCUS=1 ./Scripts/test.sh --filter TextInserterTests` prints the survey above
for whatever is open.

Not tested, and it is the half that matters:

- **No paste was sent.** Nothing here synthesises a key press into the session of the
  person at the machine. What is verified is the decision for each application, with the
  real lookup. That the text then arrives in an Electron window is for them to see.
- That browsers, and applications built from them, turn secure input on in a password
  field. It is how they are understood to behave; it was not measured here.
- Pasting where nothing takes text does nothing in most applications, and the panel will
  have said 已貼上. The sentence is in the history.
- The clipboard is put back 0.3 s after the paste, as before. An application slower than
  that to read it would paste what was there before.

## 30. A microphone opened at the key, and a sound that says now

2026-12-19, the same day. The person using the app decided backlog 18d: open the
microphone when the key goes down, and play a sound when they may speak, "so that I know
when I can start" and the first words are not lost.

### The first recording after a launch waited three seconds

Read from the app's log before anything was changed. The first recording after the
relaunch: `recording started in 3211 ms`. Every one before it that afternoon: 460 to
488 ms. The system's log for those three seconds shows the first Core Audio property
query the process had ever made being answered 2.7 s after it was asked, while the system
set up its own side of input processing; the usual 0.46 s of the device starting came
after that. The copy that ran in the morning had paid this when its settings window
listed the microphones, which is why it had not been seen.

`InputDevices.warmUp` asks those questions at launch, on the recorder's queue, and starts
no device, so no microphone light. `AudioRecorder.warmUp` logs how long it took.

| | first time | again |
|---|---|---|
| the app, at launch | 2778 ms | |
| a test process, which the system sets nothing up for | 67 ms | 0.9 ms |
| which device a recording would use, asked when warm | | 0.7 to 1.0 ms |

A recording begun during those three seconds waits its turn behind them, as it would
have waited anyway. The indicator is on screen meanwhile.

### Opened when the key goes down

The hold is understood at 0.5 s and the device takes 0.47 s to start, so a microphone
opened at the key is listening when the hold is understood.

- `ModifierHoldPolicy` has two more decisions: `prepare` when the key goes down alone,
  and `abandon` when that press turns out to be a tap or a shortcut. Every `prepare` is
  followed by `start` or `abandon`; five endings are tested.
- The controller opens the microphone on `prepare` and shows nothing. On `abandon` it
  closes it. As a last resort it closes one that has been open three seconds with no
  hold. Nothing heard before the hold is certain is kept: `discardCaptured` empties the
  recording at that moment and capture goes on.
- A `begin` that is ended before its turn on the recorder's queue is not opened at all
  and is told `Abandoned`. A key tapped five times in a second asked for five openings
  one after another, with the press that was meant waiting behind them.
- A Bluetooth microphone, or a phone's, is not opened early. Headphones leave their
  music mode for it and a phone chimes. Those are opened when the hold is certain, as
  before, and the indicator says 麥克風啟動中… meanwhile.

The cost is the one 18d named. Right Command pressed as part of a shortcut opens the
microphone for the tenth of a second until the other key arrives, with its light on.
Nothing is kept and nothing is recognised. The setting 按下按鍵就先開麥克風 turns it off.

### The sound

How long each system sound takes to fall below 1% of its peak:

| Tink | Frog | Morse | Basso | Pop |
|---|---|---|---|---|
| 0.04 s | 0.11 s | 0.14 s | 0.16 s | 0.21 s |

Tink, at 0.7 of full volume. Played from a test process and recorded by the display's
own microphone, three times:

- loading it: 22 ms. Asking for it to play: 31 to 61 ms, on the thread that asks. Both
  are now done on a queue of the sound's own;
- it reached the microphone 215 to 245 ms after it was asked for (two rounds; in the
  third the room was louder than a tenth of it), at a peak of 0.039 to 0.046 of full
  scale.

So it cannot be kept out of the recording by waiting 0.1 s, and keeping it out would
mean dropping the first quarter second after the person is told to speak. Whether it
needs keeping out was measured instead, on the synthesised sentence of acceptance
case 001, with both engines:

| what was recognised | runs | result |
|---|---|---|
| Tink, Pop or Morse at full volume laid over the start of the sentence | 6 | the same text as without |
| the sound and then silence: at the measured level, at 0.3, and in a 0.8 s recording | 6 | nothing, as for silence alone |
| the sentence beginning 0.12, 0.16, 0.25 and 0.45 s into the recording, in three different rooms of synthetic noise, with the sound at the measured level and at 0.3, each against the same recording without it | 48 comparisons | below |

Of the 48: 34 identical, 9 differing only in the width of a comma, and 5 in one word. Of
those five, four were a wrong word made right and one a right word made wrong, all in
the two names and one verb that this synthetic voice leaves on the edge. The same verb
was wrong in all three recordings that began 0.16 s in and had no sound at all: where
the sentence sits in the recording moves a word more reliably than the sound does.

**Listening begins when the hold is certain, and the sound is asked for at that moment
and left in.** With the microphone already open that is 0.5 s after the key went down.
The person had suggested a pause of about a second before starting; nothing measured
here asks for one, and the half second is one constant, `ModifierHoldPolicy.defaultThreshold`.

### Not tested

- **None of it with a key.** The decisions are tested as values and the recorder with a
  scripted device. The app was rebuilt and relaunched, and logged the 2778 ms above. It
  logs `listening N ms after the key was understood` for every recording: with the
  microphone opened early that should be a few milliseconds.
- One synthesised sentence, synthetic room noise, and the sound placed by arithmetic.
  Not a person's voice with the sound really played beside the microphone.
- Loudspeakers other than one display's. Through headphones the microphone does not
  hear the sound at all.
- Whether the light, coming on for a shortcut, is something the person minds.

## 31. Script conversion that leaves Traditional text alone

2026-12-19. Step 6, backlog 27b. Section 22 found the fault and stopped, because the
choice of rule depended on how often an engine writes Simplified at all, and that needed
a person's recordings. There are 25 now.

### What each engine writes

What each engine heard was kept before anything was done to it, and every character the
conversion then changed was checked against the sentence that had been read aloud.

| | characters heard | changed by conversion | right | wrong |
|---|---|---|---|---|
| Whisper, large-v3-turbo | 570 | 3 | 0 | 3 |
| Qwen3-ASR | 595 | 137, in 24 of 25 sentences | 133 | 4 |

The two engines are opposite cases. Whisper, with its style sentence, wrote no Simplified
character at all, so everything conversion did to its text was damage: 沉 to 沈, 干 to 乾
in 干擾, 了 to 瞭 in 了解. Qwen3-ASR writes Simplified throughout, and conversion is what
makes its text usable; its four wrong changes were 沉, 了, and 布 to 佈 twice. Neither
"always convert" nor "never convert" is an answer.

### Why ICU does it

ICU's rules were read out of the system library to see what fires (`utrans_toRules`; for
analysis only, nothing is copied from them). 3,848 rules: 2,884 for one character, and
the rest phrases. Two facts explain everything in section 22.

- **Its phrase rules are keyed on Simplified neighbours.** 干扰 is a rule and becomes 干擾.
  干擾, with its 擾 already Traditional, matches no rule and falls to the default for 干
  alone, which is 乾. A word an engine has already written correctly is exactly the word
  the rules cannot see.
- **44 of the 5,401 characters Taiwan uses most are converted when they stand alone**: 干,
  后, 么, 几, 斗, 云, 舍, 征, 采, 范, 杰, 挽, 喂 and the rest. Each is a word in Taiwan.
  And 393 phrase rules change text that has no Simplified-only character in it: 了解 to
  瞭解, 公布 to 公佈, 家具 to 傢具, 相片 to 像片, 核算 to 覈算.

726 everyday words were written the way Taiwan writes them, each built on such a
character, and put through the conversion. 128 came back changed: 輓回, 徬彿, 淋灕, 天後,
欄桿, 遠徵, 風採, 蝨目魚, 傢具, 像片. Two rules run the wrong way and write Simplified
(剃髮 to 剃发).

### What was changed

`ScriptNormalizer` still asks ICU, and then decides which of its changes to make.

1. **The text is asked which script it is in.** A character the opposite conversion would
   change exists only in Traditional. A character ICU converts alone, and that is not
   among Big5's 5,401 common characters, exists only in Simplified. A clause with at
   least two more of the first kind than the second is Traditional, and in it only
   Simplified-only characters are converted. A clause that says less goes with the whole
   text, where any majority decides, and a text that says nothing is taken for
   Simplified. One stray character is not enough to turn a clause, because a stray
   Simplified character in a Traditional sentence is what has actually been seen.
2. **A Traditional character is never rewritten.**
3. **`ConversionGuards` objects to what Taiwan does not write**: eight changes of one
   character (沉 to 沈, 了 to 瞭, 布 to 佈, 岩 to 巖, 彷 to 徬 never; 挽 to 輓, 漓 to 灕 and
   舍 to 捨 only inside listed words), fourteen words (家具, 相片, 核算, 胡同, 辟邪,
   山岳, 疏鬆, 老么, 佣金, 欄杆, 斗笠, 煙斗, 斗篷, 筋斗), and 喂 where it is a clause by
   itself, which is someone being called and not something being fed. A guard can only
   stop a change. Every character of the result is the one given or the one ICU offered,
   and a test says so.

Entries were dropped where the same characters can meet across a word boundary with the
other meaning, because nothing here knows where words end: 天后, 影后 and 歌后 (三天后,
看完電影后), 文采 (本文采用), 斗六 and 斗大 (奮鬥六年), 么女 and 么弟 (什么女生), 夸克 and
夸父 (自夸克服). Surnames are not guarded: 范, 于, 朴 and 杰 are converted as the words
they also are, and a name belongs in the dictionary, whose terms conversion cannot touch.
The dictionary now indexes each term under every spelling conversion can leave it in
(`spellings(of:)`), since that depends on the sentence around it.

### After

The same engine output, converted again. The engines were run a second time and heard
exactly what they heard the first, so the difference is the conversion's alone.

| | changed | right | wrong | recognised | typed | 
|---|---|---|---|---|---|
| Whisper | 0 | | 0 | 16.4% to 15.8% | 15.8% to 15.0% |
| Qwen3-ASR | 133 | 133 | 0 | 17.2% to 16.6% | 16.4% to 15.6% |

Two characters in the 25 sentences still differ from the reference in script alone, and
both are an engine's own choice among Taiwan's spellings, left as written: 台北 where the
sentence had 臺北, and a 公佈 that Whisper itself wrote.

The word list, 714 words once duplicates, names of living people and one Simplified
spelling were taken out, is `Tests/Fixtures/script/taiwan-words.txt`:

| the word was written | wrong before | wrong now |
|---|---|---|
| in Traditional, inside a Traditional sentence | 123 | 0 |
| in Traditional, alone, with nothing to tell the script by | 123 | 38 |
| in Simplified, alone | 161 | 99 |
| in Simplified, inside a Simplified sentence | 161 | 100 |

640 characters take 0.8 ms, against 0.1 ms for ICU alone.

### What is not fixed

The last row is what someone using Qwen3-ASR still gets, and it is three different things.

- **52 words ICU has no rule for.** A Simplified 复 is 復 or 複, and ICU writes 重復 for
  重复, 農歷 for 农历, 泡面 for 泡面, 兩只 for 两只, 乾嘛 for 干嘛. Nothing that only stops
  changes can repair these; it needs a table of phrases. OpenCC's is Apache-2.0 and has
  about fifty thousand. That is a dependency, and so a decision: backlog 27e.
- **34 defaults that could not be guarded safely**: 天后, 夸克, 文采, 遠征, the surnames.
  They need to know where words end.
- **14 where ICU's spelling is also Taiwan's**: 佔領, 慾望, 藉口, 兇手, 夥伴. Not errors.

And one thing is given up. Where an engine writing Traditional chooses a spelling shared
with Simplified, conversion used to move it to the other one, and now leaves it: Whisper
wrote 周末 in a synthesised sentence, and it stays 周末 where it used to become 週末. The
same rule that stops 了解 becoming 瞭解 stops that. A dictionary entry moves it back for
anyone who minds.

Not measured: a second voice; Whisper changing script in the middle of a long dictation,
which the clause rule is there for and which has not been seen; ICU's rules in another
release of the system. The guards name ICU's output, so a release that changes its rules
could leave one idle, and the tests that convert Simplified sentences would say so.

## 32. English inside Chinese

2026-12-19. Asked by the person using the app: does a sentence with English words in it
come out right?

### The text pipeline

Twelve mixed sentences through `sayingtype correct` under each profile. Nothing was
damaged. English words keep their spelling and their capitals; a comma between two
English words stays a comma and one before Chinese becomes ，; the point in 3.5 and in a
file name is left; script conversion converts the Chinese around English and not the
English; a dictionary term is found whatever its capitals.

Two things it does not do:

- **It does not put spaces between Chinese and English, or take them out.** The spacing
  is the engine's: Qwen3-ASR writes `去 university 上課`, Whisper `去University上課`.
  Whether to make that uniform is a matter of taste and is the user's: backlog 27g.
- **A term is not found when its spacing differs.** A name written in camel case in the
  dictionary, with no alias, was heard as two words (`Whisper Kit` for `WhisperKit` is
  the shape of it) and left that way. `CLAUDE.md` said Latin terms match whatever their
  spacing; they match whatever their capitals, and a different spacing has to be listed
  as an alias. Backlog 27f.

### The engines, on a person's recordings

Eight of the 25 bench sentences have English in them: twelve terms, product names and
programming words.

| | mixed sentences | Chinese only | English terms heard |
|---|---|---|---|
| Whisper | 11.7% | 17.2% | 8 of 12 |
| Qwen3-ASR | 15.2% | 15.9% | 7 of 12 |

Characters wrong after the dictionary, capitals and spacing not counted. Mixing English
in does not make a sentence worse for either engine. The terms that were missed were
missed in three ways: as another English word that sounds like it (four times across
the two engines), as Chinese characters (four, three of them Qwen3-ASR's), and as
nonsense (once). Both engines split the same two camel-case names into two words, which
is the dictionary matter above and is counted as heard.

### The engines, on synthesised sentences

Eight invented sentences with nineteen everyday English words (university, deadline,
meeting, email, schedule), spoken by a system voice.

| | words right | |
|---|---|---|
| Whisper | 17 of 19 | wrote 咖啡 for coffee, and Chinese characters for typo; capitalised eight words that had been written small |
| Qwen3-ASR | 19 of 19 | wrote one as two words |

Whisper translating a word is the engine rewriting what was said, and nothing after it
can know. It happened once in nineteen.

Not measured: a person saying these everyday words, since the bench sentences have
technical terms and no others; longer stretches of English; English with numbers in it.

---

## 33. A table of phrases for Simplified text

2026-12-19. Backlog 27e, which the user said to try. Section 31 left one thing undone:
where ICU has no rule for a word, a Simplified character gets ICU's one spelling for it,
and 重复 comes out 重復.

### What was added

OpenCC's `STPhrases.txt` and `TWVariants.txt`, from its tag `ver.1.4.2` (commit
`025f371d`), unmodified, as a resource of the core: 49,238 Simplified phrases with the
Traditional each is written as, and 39 characters of OpenCC's own standard with the one
Taiwan writes (裏 and 裡). One megabyte. No code of OpenCC's: `PhraseTable` reads the
two files and finds phrases the way OpenCC does, the longest first from the left. It
loads in about 50 ms, once.

It is a resource and not a folder at the repository root, unlike `dictionary/` and
`rules/`, because it is not something a person edits and because every
`ScriptNormalizer()` then has the same table without being handed one: the pipeline's
and the one the dictionary lists its spellings with must agree. SwiftPM's own accessor
for the bundle is not used. It stops the program when the bundle is missing, and a
missing table is not worth stopping for.

### Why it could not be taken as it is

Three things, each measured.

**It writes the spelling a dictionary gives first.** 平臺 for 平台, 傢俱 for 家具,
剋制 for 克制, 丈母孃 for 丈母娘, 揹著 for 背著. Run over its own 49,238 phrases, the
table changed what is written today in 7,912 of them, by 327 different changes of one
character. All 327 were read. Most are what the table is for (髮 or 發, 幹 or 乾, 麵,
複, 曆, 隻, 錶, 週). Thirteen are now guards in `ConversionGuards`, of which 台 to 臺 is
by far the largest at 852 phrases; and a change to a character outside the 5,401 Taiwan
uses most, in place of one inside them, is refused without being listed, which keeps out
嫋, 淩, 闇, 鵰 and thirty more.

**It has phrases so that a character is left alone, and finds them where there is no
such word.** 影后, 天后, 海里 and 文采 are in it, to keep 后, 里 and 采. So
看完电影后再说 came out 看完電影后再說, 在海里游泳 在海里游泳, 本文采用 本文采用, and
今天后来 今天后來: a Simplified character left in a sentence the system alone had right,
in the commonest construction there is. A phrase that changes nothing is therefore
believed only at three characters or more (范仲淹, 一干人, 窗明几净). The two-character
ones are given up: 天后 alone still comes out 天後 from Simplified text, as it did.

**It reads a sentence one way.** 他钟 is in the table, for his clock, and 钟爱 is too.
The longest phrase from the left takes 他钟, and 他钟爱这本书 came out 他鐘愛. Where
the table's spelling differs from the system's, and some other phrase of the table
lying over the same character writes what the system writes, the system's stands. This
can only ever fall back to what was written before there was a table. It costs some of
what the table would have fixed: 只有这只会叫 stays 這只會叫, because 只会 is a phrase.

A phrase that changes one character and keeps another is taken whole. 烟斗 is 菸斗 in
the table, and with only the change taken it was 菸鬥.

Seven words go the other way, where the system has a rule of its own and it is Taiwan's:
拉鍊, 鐵鍊, 鍊子, 干貝, 采風, 蛋捲, 春捲. And four characters: 嘆 not 歎, 濕 not 溼,
槍 not 鎗, 桿 not 杆.

### What it did

714 everyday words (`Tests/Fixtures/script/taiwan-words.txt`), each folded into
Simplified and converted back, counted wrong when it does not come back as Taiwan
writes it:

| | the system and guards | with the table |
|---|---|---|
| the word alone | 99 | 55 |
| in a Simplified sentence | 100 | 56 |
| written Traditional, in a Traditional sentence | 0 | 0 |

Six words are newly counted wrong and are not: 兇殺, 吧檯, 僱傭, 回覆, 菸斗 and 搭夥 are
all written in Taiwan, and the list happens to have the other spelling.

231 invented everyday sentences that put those characters at the edges of words
(`Tests/Fixtures/script/everyday-sentences.txt` holds the 212 that are right):

| | wrong |
|---|---|
| the system and guards | 39 |
| the table, believed entirely | 21, five of them sentences the system had right |
| the table, as it is now used | 19, none of them a sentence the system had right |

Two of the nineteen differ from the list only in a spelling Taiwan also writes (唸書,
很兇). The seventeen that are wrong were wrong before: 不太后悔 (the system has 太后
too), 包包里 and 公司里, 很准, 很困, 衝一杯咖啡.

The 25 bench recordings:

| | recognised | corrected | exact |
|---|---|---|---|
| Whisper, before and after | 15.8% | 15.0% | 2 of 25 |
| Qwen3-ASR before | 16.6% | 15.6% | 6 of 25 |
| Qwen3-ASR after | 16.4% | 15.4% | 7 of 25 |

Whisper writes Traditional, and Traditional text is not looked up, so nothing of its
changed.

### What is not done

- Seventeen of 231 everyday sentences, above. Most need to know where a word ends.
- A name: 姓范 is still 姓範, 于先生 於先生. A name belongs in the dictionary.
- 不准 and 不準 cannot be told apart, and are left as written.
- OpenCC's other tables are not used. `TWPhrases` changes words (软件 to 軟體), which
  is rewriting what was said; `STCharacters` would replace the system's choice for every
  single character, and nothing measured asks for that.

---

## 34. A pause while speaking

2026-12-19. Reported by the person using the app: when they stop to think in the middle
of a sentence, what comes out is not one sentence, and the comma is gone.

### Where it was

Not in what is typed. In the preview (section 26). Past ten seconds the preview settles
the beginning: it decodes the recording up to a quiet moment one last time and keeps
that text. The quiet moment is, more often than not, where the person stopped to think.
And an engine given a stretch of sound closes it with a full stop, whatever it is, so
the settled text ended in one. The preview drops that full stop from the end of what it
shows, for exactly this reason, and did not drop it from what it settled. A test said
why not: "a pause is where a sentence ends".

Five of the bench recordings run together into one, with a two-second pause inside each
sentence, through `sayingtype live` with Qwen3-ASR. The last preview had ten full stops,
six of them in the middle of sentences, of the shape 我昨天讀。這本書的時候。想到一件事
(not the words that were said, which are the person's own). What was typed after
release had five, all at the ends of sentences.

### What was done

The full stop of a settled piece is no longer taken from the piece. It is taken from
the attempt before, which heard at least two and a half seconds past that point: the
last few characters of the piece are found in that earlier text, near where they are
expected, and whatever follows them there is what is written, a comma, a full stop or
nothing. The two attempts often differ in a word, so only the ending is looked for.
When it cannot be found, a comma: a comma where a sentence ended is a small thing.

The same recording afterwards: no full stop in the middle of a sentence. The last
preview is punctuated as what was typed, but for two commas in its final sentence, the
part still being decoded. A second recording, with pauses of a second and a half, had
one such full stop before and none after. The preview was typically 0.32 s and 0.37 s
behind on the two before, and 0.31 s and 0.34 s after; nothing more is decoded.

### What was looked at on the way

Whether a pause changes what is *typed*. The 25 bench recordings with a pause of one,
two and four seconds put in at the quietest moment inside each, as noise at the level
of the room, and five run together with pauses between and inside.

| | full stops, no pause / 1 s / 2 s / 4 s | commas | no mark at all |
|---|---|---|---|
| Qwen3-ASR | 24 / 24 / 24 / 24 | 27 / 29 / 29 / 26 | 0 / 0 / 0 / 0 |
| Whisper | 26 / 30 / 30 / 30 | 16 / 14 / 13 / 12 | 0 / 1 / 2 / 3 |

Qwen3-ASR, which is what this person's app is set to, punctuates the same with a pause
as without, and lost no text in any of 100 recordings. Whisper turns a pause into a
full stop, loses its commas, and in three of 25 at four seconds wrote no punctuation at
all. **In two of the 25 long recordings, of 40 s each, Whisper lost a third or more of
what was said**, the end of it. That is the default engine dropping text, and it is
backlog 18e. It has not been looked into.

One thing about the method. The first pauses were made by playing the quietest fifth of
a second of each recording forwards and backwards. Both engines heard that as a syllable
said over and over, and wrote 謝謝啊 five times and sixty. A stretch that short,
repeated, is not silence, and those results were thrown away.

### What is not done

- A recording over a minute is cut at quiet moments for the *final* text too, by
  `AudioSplitting`, and each piece's full stop is kept. The same fault, in what is
  typed, for a dictation longer than any yet made. Backlog 18f; mended in section 72.
- Not seen by the person: this was measured from recordings with pauses put in.

---

## 35. Spaces between Chinese and English

2026-12-19. Backlog 27g, decided by the user: add them, everywhere.

Two rules in `rules/default.yaml`, so in every profile: a space between a Chinese
character and the English word after it, and between an English word and the Chinese
character after it. A word is letters, or letters with digits and the marks that belong
inside names, so GPT4, 3D, C++ and Node.js are each one. A number with no letter in it
is not a word here, and 我有3個 is left as it was heard: the decision was about English.
Nothing is put next to punctuation. A dictionary term gets its space beside it and
never inside it, which the rule engine already guaranteed for an insertion.

T恤 becomes T 恤, and A咖 A 咖. That is what "everywhere" means, and it is what the
convention does; a person who wants one kept whole lists it in their dictionary.

It reaches the preview too, which goes through the same pipeline.

---

## 36. Qwen3-ASR as the default engine

2026-12-19. Decided by the person using the app, who has it set to Qwen3-ASR, does
their writing with it, and finds its results the best of the engines offered.

What there is to go on, all of it one voice:

| | Qwen3-ASR | Whisper large-v3-turbo | |
|---|---|---|---|
| characters wrong, 25 recordings, recognised | 16.4% | 15.8% | sections 25 and 33 |
| after correction | 15.4% | 15.0% | section 33 |
| the wait for a sentence | 0.23 s | 0.87 s | section 25 |
| behind the speaker, in the preview | 0.3 s | 1 s | sections 26 and 34 |
| full stops in 25 recordings: as recorded, then with a 4 s pause | 24, 24 | 26, 30 | section 34 |
| recordings of 25 with no punctuation at all, 4 s pause | 0 | 3 | section 34 |
| long recordings of 25 that lost a third of the text | 0 | 2 | section 34 |
| everyday English words right, of 19, synthesised | 19 | 17 | section 32 |

Accuracy does not separate them. Speed does, and what happens at a pause does more: a
person dictating stops to think, and an engine that loses the end of what was said has
failed in the one way nothing after it can mend.

What was wanted before this and has not happened (backlog 13e): a second voice, a second
microphone, and a first run that shows the download. The model is 2.5 GB against
Whisper's 1.5 GB. While it arrives the settings window says 第一次使用，正在下載並載入，
需要幾分鐘, a key press says the model is still loading, and nothing says how far it has
got. The load is given an hour before it is called failed, where a model already on disk
is given five minutes.

What changed:

- `DictationController.defaultModel`, and the order of the settings' list. Somebody who
  never chose an engine had Whisper and has Qwen3-ASR from the next launch, with the
  download. Somebody who chose keeps what they chose.
- `sayingtype transcribe` and `sayingtype live` with no `--model`, and `sayingtype bench`
  with no `--models`, which now compares Qwen3-ASR with large-v3-turbo.
- Nothing in either engine.

The acceptance recording, run the same day through `sayingtype transcribe` with no model
named and with Whisper named, shipped dictionaries only, no vocabulary sent: both give
the expected sentence. Qwen3-ASR heard every name and wrote the title marks itself;
Whisper heard 奧德塞 and 卡妙, which the dictionary knows.

Not done: dictation with the default by anyone else. A release build is the only one
worth running it in; unoptimised MLX is three times slower.

---

## 37. A person's own rules

2026-12-19. Step 7 of the second plan, at the user's word. A personal dictionary says
"this, wherever it is, is that". It cannot say "this is wrong after 明天 and before 見",
and thirteen of one person's corrections were of that kind: a regular expression over
the sentence and what to write instead. The import had counted them since
2026-12-16 and left them behind.

### What was built

- **A folder of rules of one's own**, `~/Library/Application Support/SayingType/rules/`,
  in the format of `rules/`. Every file in it applies whatever the profile, after the
  shipped rules, in name order, a later file over an earlier one. After, because such
  a rule is written against text as the shipped rules leave it, with its punctuation
  settled; and because a file there may switch a shipped rule off by its identifier,
  which is how somebody who does not want the spaces of section 35 says so.
- **`sayingtype import-vocabulary` converts them.** The pattern is carried over nearly
  as it is. The replacement is rewritten from `\1` to `$1`. A rule that cannot be
  carried over is left out with its reason, and none of the thirteen was.
- **The app and the command line pass the folder in**, and tests never do, as with the
  dictionary. The settings window opens the folder.

### Three things found on the way, each of which would have been silent

**A rule that matched its company replaced its company.** `(明天)在(見)` to `$1再$2`
matches four characters and changes one. The engine replaced all four. That recorded
明天 and 見 as the rule's work, which is untidy; and when either was a dictionary term
the edit was refused, as an edit to a dictionary term must be, and the rule did
nothing. So a correction written with its context failed in exactly the sentences
where the dictionary had been at work, and said nothing. One of the thirteen is of
this shape with a dictionary term in its context, and did nothing until this was
mended. The engine now takes away what the match and its replacement share at the
start and at the end, and edits the rest. Every shipped rule writes what it wrote
before: all 449 tests passed unchanged. What `--explain` prints is the character that
changed.

**A reference to a group the pattern does not have is replaced with nothing.** `$3`
where there are two groups deletes the text it was meant to keep, with no error. And
`\1`, which is how Python and most editors write a reference and how these thirteen
were written, is read by this engine as the digit 1. Both are now refused when the
file is loaded, with the rule named, as is a pattern that does not compile, which
used to throw on every sentence and reach the person as "recognition failed".

**A slip in a hand-edited file stopped dictation.** A personal dictionary that does not
parse still does, and the recording is lost with it: the pipeline is built before the
recogniser is asked. For rules that was not acceptable, a regular expression being
easier to get wrong than a list of names. A file of a person's own rules that cannot
be used is left out, the rest goes on, and the pipeline says which file and why. The
command line prints that on standard error. The app shows it in its menu and its
settings, and builds its pipeline at launch now, so that it is said before the first
sentence and not after. The log has the file's name and not what is wrong with it,
which quotes the file.

### What it did

The thirteen, each on the sentence its author had noted beside it: thirteen right.

The 25 bench recordings, with and without the folder: Qwen3-ASR 15.4% of characters
wrong and 7 exact both ways, Whisper 15.0% and 2. None of these sentences has what the
rules look for, so this says only that they do no harm there.

They were written for going over a transcript afterwards, by somebody reading it. Run
on every sentence as it is said, two of them catch ordinary speech: one changes an
everyday noun whenever 的 follows it, and one changes another after any of three
everyday words. Tried on invented sentences, both did. The first was narrowed and the
second switched off, in a file of the person's own beside the imported one, which the
import does not touch; and they were told, since it is their rule and their decision.
The mechanism is the ordinary one: a later file redefines a rule by its identifier, or
lists it under `disable:`. An identifier is made from the rule's own text, so it stays
the same when the source is reordered or added to.

### What is not done

- A change to a personal file takes effect when the app is next started. The pipeline
  is built once. Backlog 27h.
- A personal dictionary that does not parse still stops dictation. Backlog 27i.
- A dictionary entry's conditions are spelled `notPrecededBy`, and one spelled
  `not_preceded_by` is ignored without a word, leaving the entry with no condition.
  Met while adding a term by hand on the same day. Backlog 27j.
- A rule is trimmed at its two ends only. One that changes two separate places in one
  match still edits what lies between them.
- Named groups are carried over in a pattern and not in a replacement, which this
  engine has no notation for.


## 38. A history window, and teaching a word from it

2026-12-19. Step 8 of the second plan. The menu held the last twenty sentences, each to
be copied. It could not say what had been done to one, and when a word came out wrong
there was nothing to do about it short of opening a YAML file.

### What was built

- **A window**, 歷史記錄, opened from the top of the menu's history. Every sentence since
  the app was opened, newest first, up to a hundred; the menu still lists twenty. Each
  has its text, to select or copy, and under it what the dictionary and the rules
  decided, one line a change, with what the engine wrote on the left. What is done the
  same way in every sentence is counted on one line and not listed: characters
  converted, marks widened, spaces added. A sentence from Qwen3-ASR has a dozen of
  those before anything worth reading has happened. The engine's own text is one click
  away. Still in memory only, and gone when the app quits.
- **教它一個詞**, on every sentence: what it wrote, what it should have been. Before
  anything is kept the form says what that sentence would become, by running it again
  from what the engine wrote, once as things are and once with the lesson. Kept, it
  applies from the next sentence; the app reads its dictionary again by itself.
- **A guess can be taken.** Where pronunciation matching thought of a term and held
  back, the row says so, with a button that makes it a lesson. Until now those were
  counted in the result panel and lost.
- **`sayingtype teach`** does the same from the command line, with `--try` for the
  sentence and `--dry-run` to write nothing.

### Where a taught word goes

Into one file the app owns, `added-in-app.yaml`, in the person's own dictionary folder.
Never into a file they keep by hand, which has their comments and their order. The
loader reads it last because it is that file, not because of where its name sorts.

**It adds an alias and does not declare the term again.** Declaring a term again
replaces it, which is how a person overrules a shipped entry, and is the wrong thing
here: one new alias for 《奧德賽》 would have to carry a copy of the shipped entry's
category, its conditions and its other aliases, and the copy would hide whatever the
original gained later. So an entry may say `extends: true`, and then it only gives its
aliases to the term of that name, wherever that was declared. The title stays in
`books`, and the rule that reads 跟 as 和 between two book titles still fires for the
new alias. With no such term anywhere it is an ordinary entry.

**What the person typed is checked against the dictionary first.**

- The word they meant is looked up. If the dictionary writes it its own way, the lesson
  takes that spelling: 奧德賽, typed bare, is taught as 《奧德賽》. Otherwise there
  would be two terms and the same book written two ways depending on how it was
  misheard. The form says that it did this.
- What was written wrongly may not be how the dictionary writes a term. That would
  leave the term's other aliases writing a word the next pass changes again, and the
  pipeline's promise is that a second pass changes nothing. Refused, with the reason.
- One character is refused. Replaced everywhere it is a different word in most places;
  that is what a rule with its context is for.
- What the dictionary already does is refused as already done.
- Capitals alone can be taught, `iphone` to `iPhone`, and make a term with no alias,
  since an English term is matched whatever its capitals.

### Found on the way: a change could not be read

`--explain` on a sentence from an engine that writes Simplified, before:

```
读奥 -> 讀
德赛 -> 《奧德賽》
```

Every character accounted for, and neither line true. Conversion marks a run wherever
characters changed, with no regard for words: 读奥 became 讀奧. The dictionary then
took 奧德賽, half of that run and all of the next. When part of an edited run is
replaced, its origin has to be counted once, and it was left whole with the part that
survived. A list of changes made of such lines would have misled on every sentence
Qwen3-ASR writes with a dictionary term in it.

A run whose origin is as long as itself was changed character for character, which is
what conversion does. Such a run is now divided where it is cut and each part keeps
its own share. After:

```
读 -> 讀
奥德赛 -> 《奧德賽》
```

An edit that changed the length is left as it was, whole with what survives, because
nothing says which character became which. What is typed is the same either way: all
479 earlier tests passed unchanged.

### Measured

Trying a lesson on a sentence, with five hundred terms loaded and pronunciation
matching on, in a build with no optimisation: 84 ms, against 25 ms for the sentence
alone. It is done once for each change to the form, and remembered while the row is
drawn again.

The window was drawn in each of its states, and the real one put on the real screen
without taking the keyboard: it opened 580 by 620 with its sentences in it, and the
application in front stayed in front.

Through the command line, into a scratch folder: a word taught, the next sentence
written with it and its rule, a second pass changing nothing, the three refusals, the
file readable by its owner alone.

### Noticed while starting the new build

The audio system is woken at launch (section 30) and the log says how long it took to
answer. The first start of a copy that had just been built and signed: 10.5 s. The
same copy stopped and started again: 2.6 s. The step before this one gave the same
pair, 10 to 11 s and then 2.2 to 2.7 s, and was put down at the time to starting too
soon after stopping; eight seconds were left between them here, both times, so it is
not that. It looks like the price of a binary the system has not seen. A person meets
it once for each build, and a recording asked for in those ten seconds waits.

### What is not done

- Nobody has pressed the button. The form's checks and what is written are tested, the
  window was looked at; the click, the typing and the paste into the fields are for a
  person.
- A word cannot be untaught from the window. The file can be edited, and the window
  opens it in Finder; a hand edit takes effect at the next start. Backlog 27h.
- One edit cannot be taken back in a sentence already typed elsewhere. Backlog 25.
- Text a rule removed is not shown as a change: a removed run leaves nothing behind to
  carry the record, here or in `--explain`. Backlog 25b.
- The word that was wrong has to be typed or pasted into the form. Selecting it in the
  sentence does not fill it in.
- A taught word is always exact. It cannot be taught with a condition, which is what
  the hand-kept file and the rules are for.

## 39. Sounds that are not the sentence: an evaluation, nothing built

2026-12-19. Reported after a day of dictating with Qwen3-ASR: filler words appear that
were not meant, and sounds from nearby seem to become words. The question put was
whether noise reduction is the answer. Measured before answering, on the 25 bench
recordings with sounds added to them, and on clips with no speech at all. In those
recordings the voice sits at -34 dBFS and the room at -56.5, through a display's
microphone.

Every added sound is synthetic and levels are relative to the speaker's own. The
"voice far off" is a system voice reading an invented sentence, dry, turned down. The
"hum" is 0.45 s of harmonics of 130 Hz at the speaker's level, standing in for the
sound a person makes while thinking. One sentence is worth 0.4 to 1 point here.

### What becomes words and what does not

No speech at all, eighteen clips. Nothing is written for digital silence, the room
itself, pink noise at -50, -40 and -30 dBFS, white noise at -45 and -35, key presses
loud and soft, the cue sound, or bursts of breath. Two things are written: the hum, as
嗯, and the voice far off, in full and nearly right, at 11, 18 and 24 dB below the
speaker's level, the last of which is the level of the room.

The 25 recordings with a second and a half added at each end, Qwen3-ASR, characters
wrong before the dictionary:

| what was added | wrong | exact | added against clean | of them fillers |
|---|---|---|---|---|
| nothing | 16.4% | 6 | | |
| the room, both ends | 16.4% | 6 | 2 | 1 |
| a breath before and after | 16.6% | 5 | 2 | 1 |
| key presses in the pauses | 16.6% | 6 | 2 | 1 |
| key presses throughout | 15.0% | 6 | 1 | 0 |
| a hum before | 21.1% | 0 | 25 | 24 |
| a hum after | 20.4% | 1 | 20 | 19 |
| a voice far off in the pauses, 24 dB down | 17.8% | 5 | | |
| the same, 18 dB down | 22.7% | 4 | 35 | 1 |
| the same, 12 dB down | 30.6% | 3 | | |
| a voice far off under the speech, 18 dB down | 17.8% | 6 | 1 | 0 |
| a fan, 15 dB below the voice | 20.4% | 4 | 6 | 0 |
| a fan, 10 dB below | 21.1% | 3 | 9 | 1 |
| a fan, 5 dB below | 37.5% | 2 | 13 | 0 |

So: noise that is not a voice does not become a filler word, and up to a fan 10 dB
below the voice it costs a few ordinary mistakes. A voiced sound made by the speaker
is written, as 嗯 or 哦 about equally, in a clause of its own: `嗯，` at the start of
23 of 25, `。嗯。` at the end of 19. And somebody else's voice is written whenever the
speaker is not talking over it, however faint; talked over, it does not get in.

Whisper large-v3-turbo on the same hum: 16.4% against its own 15.8%, and no sentence
begins with a hesitation. It writes 嗯 for the hum alone and drops it before speech.
It writes the far voice as Qwen3-ASR does (21.1%). The fillers are a difference
between the engines, and Qwen3-ASR is the one writing what it heard.

### Noise reduction

The system's voice isolation unit (`AUSoundIsolation`), run offline over the same
files. It does what it says: the fan in the pauses went from -45 dBFS to -109.

| | as recorded | after isolation |
|---|---|---|
| clean | 16.4% | 18.2% |
| a fan, 15 dB below | 20.4% | 20.2% |
| a fan, 10 dB below | 21.1% | 25.9% |
| a fan, 5 dB below | 37.5% | 47.0% |
| a voice far off in the pauses | 22.7% | 27.1% |
| a hum before | 21.1% | 21.3% |

Worse or no better in every row, and neither the hum nor the other voice is removed:
both are voices, and voices are what it keeps. The recogniser was trained on noisy
speech and loses more to what the cleaning does to the voice than it gains from the
quiet. One denoiser, at full strength; nothing here says another would differ.

### Two things that did something, as prototypes outside the app

**A rule over the text.** A clause that is nothing but a hesitation sound (嗯 呃 哦 喔
欸) is dropped, unless it is the whole utterance. On what the engine wrote: a hum
before, 21.1% to 16.6% and 24 fillers to 1; a hum after, 20.4% to 16.8% and 19 to 1;
the clean sentences untouched. It also drops 喔喔喔 from 喔喔喔，我懂了, which was said
and meant. That makes it a setting to be asked for, by the first principle of this
project, and not a default.

**A gate on level.** What is more than 15 dB below the recording's own voice, and not
within a quarter second of it, turned down 30 dB before recognition. Clean, 16.4% to
16.2%. A voice far off in the pauses: 24 dB down, 17.8% to 16.6%; 18 dB down, 22.7% to
19.4%; 12 dB down, 30.6% to 31.8%. Under the speech, 17.8% to 18.8%. It works when the
other voice is far quieter than the speaker and not otherwise, and through a
microphone at arm's length a person two metres away is only some 10 dB quieter. It
would earn its place with a microphone close to the mouth, which is also the thing
that most reduces the problem by itself.

### Not measured

A real cough, a throat being cleared, lips, a chair, music with singing, a real second
person in a real room with its echo, and the reporter's own hesitations, of which
there is no recording. The hum stands in for the last and may flatter the rule.

## 40. The hesitation rule, and a record of what a rule removes

2026-12-19. Section 39 ended with a rule that worked as a prototype and a reason it
could not be a default. The user asked for it. It is built as something to be asked
for, and with it the thing it needed first: a rule that removes text now leaves a
record of what it removed.

### The rule

`fillers.hesitation-clause`, in `rules/default.yaml` with `enabled: false`. It drops a
clause that is one of 嗯 呃 哦 喔 欸 誒, repeated or not, and nothing else. Three shapes,
tried in this order at each place:

| where | heard | written |
|---|---|---|
| the clause opens the text | `嗯，我覺得可以` | `我覺得可以` |
| between a comma and a full stop | `我覺得可以，嗯。那是降噪嗎` | `我覺得可以。那是降噪嗎` |
| after any mark | `我覺得可以，嗯，那是降噪嗎` | `我覺得可以，那是降噪嗎` |

The second exists so that the full stop is the mark that stays. What it leaves alone,
each of them a test:

| heard | why it stays |
|---|---|
| `嗯。` `哦！` `嗯，嗯。` | it is the whole of what was said, and is an answer |
| `他說哦，原來如此` `好喔，那就這樣` `這個嗯怎麼說` | it is inside a clause, a word of the sentence |
| `你說什麼，嗯？` `好，哦！` | nobody hesitates with a question mark or an exclamation |
| `嗯哼，好` `喔對，我忘了` | the clause has something else in it |
| a dictionary term with such a clause in it | a rule may not open a term |

The first row needed something the rule schema did not have. A pattern sees the place it
matches and not the whole text, so `嗯。` said alone would have been dropped and nothing
typed. `when: unlessWholeText:` is a regular expression; where all of the text matches
it, the rule applies nowhere. It is checked when the file is loaded, like the pattern.

What it costs is the last row of section 39 and is still true: `喔喔喔，我懂了` loses
its 喔喔喔, which was meant. That is why it waits.

### Asking for it

A rule with `enabled: false` could already be written and nothing could switch it on.
Now three things can, all by the rule's identifier:

- the app's setting 去掉停頓時的「嗯」, off until switched on, greyed in Raw mode, with a
  note under it that says what is dropped and what is not;
- `--enable-rule fillers.hesitation-clause` on `correct`, `transcribe`, `live` and
  `bench`;
- `enable:` in a rule file of one's own, beside `disable:`.

The setting and the flag are applied to the shipped rules before a person's own files
are read, so a file that lists the rule under `disable:` has the last word. Within one
file, off wins over on.

### What a rule removes is recorded (backlog 25b)

`AnnotatedText.replace` ended by discarding every run with no text, so an edit that
replaced something with nothing left no run to carry it. `--explain` said `nothing
changed` when two spaces had been collapsed, and `original` no longer gave back what
was recognised. A rule that removes words would have been invisible in the one window
built to show what was done.

A run with no text is now kept when it has an origin: the record of a removal. What had
to hold for that, each of them a test:

- it is nobody's neighbour, so a condition on what stands beside a match sees past it;
- something inserted where it stands does not land on it, which would drop it;
- a later edit across it takes what it removed into its own origin, and a later edit
  that begins or ends at it leaves it alone;
- it has no text to protect, so a lower layer may write across one a higher layer left;
- removing what an earlier edit inserted leaves nothing, because nothing heard was
  removed;
- all the text can be removed, and something written where it was.

Every reader of the runs outside `AnnotatedText` asks only which are changes, and a
removal is one. The 529 tests from before passed with no change. What a person sees:

```
$ sayingtype correct --enable-rule fillers.hesitation-clause --explain \
    -- "嗯，我覺得可以，嗯，那是做降噪的方式嗎"
我覺得可以，那是做降噪的方式嗎

  嗯， -> (removed)   [rule: fillers.hesitation-clause]
  嗯， -> (removed)   [rule: fillers.hesitation-clause]
```

The history window lists each as `嗯， → （去掉）` with the rule's tag. A space taken
out is counted with the spaces put in, on the line that counts them, where before it
was not counted at all.

### Measured

Qwen3-ASR, Correct mode, the 25 bench recordings. The hum set of section 39 was deleted
with its scratch folder, so the hum was made again to the same description: 0.45 s of
harmonics of 130 Hz at the speaker's own level, a third of a second from the sentence.
It is not the same sound sample for sample, and it was heard differently after the
sentence: written in 5 of 25 here, against 19 there. Before the sentence it was written
in 23 of 25, as it was there.

| recordings | recognised | corrected, rule off | corrected, rule on | exact, off | exact, on |
|---|---|---|---|---|---|
| as recorded | 16.4% | 15.4% | 15.4% | 7 of 25 | 7 of 25 |
| a hum before | 21.1% | 20.4% | 15.8% | 0 of 25 | 5 of 25 |
| a hum after | 18.0% | 17.2% | 16.4% | 4 of 25 | 6 of 25 |

Sentences beginning `哦，`: 23, and none with the rule. Sentences ending `。哦。`: 4,
and none with the rule. One more ended with 哦 joined to its last clause with no mark
before it, which is how 好哦 is written, and the rule leaves it. Nothing in the
recordings as they were made was changed by the rule.

What is left of the gap is not the sound's own character but what the sound did to the
hearing of the sentence beside it, which no rule over text reaches.

The preview goes through the same pipeline. `sayingtype live` on one of the hum-first
recordings, with the rule: 嗯 at 0.54 s and 哦 at 0.84 s, while the sound was all that
had been heard and so the whole of the text; from 2.26 s the sentence, without it.
Without the rule every line from 2.19 s began `哦，`.

### Tests

552 in 60 suites, from 529 in 57. Sixteen sentences the rule changes and fifteen it
leaves, the record, a second pass, a dictionary term, a person's own files asking and
refusing, and the 226 everyday sentences of `Tests/Fixtures/script/` unchanged by it;
rules that wait to be asked for; eight on the record of a removal; the setting, kept
and announced; the history row. The settings window and a history row with two
removals were drawn and looked at, and the real windows shown.

### Not done, and not known

- Nobody has dictated with it switched on. Every number here is from a synthetic hum.
- A hesitation the engine joins to a clause stays, as above.
- 那個 and 就是 said as fillers are words everywhere else, and no rule over text can
  tell which they are. English "um" is not looked for.
- Another voice in the room is section 39's other finding and nothing here touches it.
- The setting takes effect at the next sentence, by loading the rules again. Nobody
  has switched it in the real window.

## 41. What a sentence gets when it ends

2026-12-19. Asked by the person who uses it, after a day of the result panel: the text
goes into the page nearly everywhere now, so why is so much put up after every
sentence? A word that it went in, rising away, and if it did not, that it failed and
that the history has it.

What was shown until now, after every sentence, for 1.5 s: a panel 420 points wide with
the sentence, what the engine heard where that differed, a count of corrections and
characters, and three buttons. It was built when insertion failed often and nothing
else kept the sentence. Insertion now fails rarely (section 29) and the history keeps
every sentence (section 38), so the panel was repeating the page.

### What is shown now

`ResultPanel.Outcome.ending` is the whole decision, as a value, with tests:

| how it ended | shown | with the setting off |
|---|---|---|
| written and read back | 輸入成功 in the indicator | nothing |
| pasted | 已貼上 in the indicator | nothing |
| did not reach the cursor | the panel's short form | the same |
| nothing was heard | the panel, with the reason | nothing |

The word stays 0.8 s, then rises 14 points as it fades over 0.22 s, and the indicator
it is in never takes a click. One constant sets the stay (`ResultPanel.noticeStay`).

A paste is still not called a success. It is sent to whatever has the keyboard and not
seen to arrive, which is the finding of section 29, so the word for it is that it was
pasted. Most of what this person types into is pasted into.

The short form says 輸入失敗，可到歷史記錄找回, then why, then nothing else but the
button to the Accessibility settings when a permission is what is missing. The
sentence, what was heard and the three buttons are gone from it: the sentence is on the
clipboard and in the history. It stays 4 s and the pointer holds it, as before. The
whole panel is still there for whoever asks to see the last sentence again from the
menu.

The setting is now called 輸入完成時顯示提示, under the key it had.

### The rise, on the real screen

`FloatingPanel.leave` animates the window's frame and opacity. Three things about it
were decided by what can go wrong:

- It is taken off the screen by the clock and not by the animation's own ending, so it
  goes whether or not anything drew it going.
- Shown again while it is on its way out, which is a key pressed straight after a
  sentence, it must come back whole. An animation in flight goes on writing the frame
  and the opacity until another replaces it, so `show` replaces it with one that takes
  no time.
- With Reduce Motion on it fades where it is.

`OnScreenTests`, on the real panel: half way through, opacity 0.63 and risen 5 points,
so it is drawn going; left alone it was off the screen when looked for half a second
after it was told to go, and the next thing shown was at its resting frame at full
opacity; shown again half way
out, it is visible, at its resting frame, at full opacity, and was photographed whole
with its corners and its shadow. Nothing became the key window and the application in
front stayed in front.

### A fault found on the way

The notice 辨識失敗 has never been seen by anyone. It was shown in a `catch` and the
function's `defer` hid the indicator on the way out, in the same turn of the run loop.
A failure to recognise looked like nothing having happened. The indicator is no longer
hidden in the `defer`; each way out of `finish` says what becomes of it.

### Not checked

Nobody has dictated with this. Whether 0.8 s is right is a guess, inside the one to
two seconds asked for on 2026-12-18, and it is theirs to change. The paste itself is
still not sent from a test.

## 42. A person's own files: read again, forgiven, and checked

2026-12-19. Three small faults filed over the last two steps, all about files a person
keeps by hand in their own two folders (backlog 27h, 27i, 27j).

### A changed file is read again (27h)

The pipeline was built once. Somebody trying a rule had to quit the app and open it
again to see it. `PersonalFilesStamp` is which files the two loaders would read, with
each one's size and the time it was last written; the loaders are asked which files,
so it cannot come to watch a different set. The app takes one before every sentence
and builds the pipeline again when it differs from the one it was built with. It is
taken before the files are read, so a file saved while they are being read is seen
the next time.

On the folders of the person who uses this, four files: 130 microseconds, in a debug
build. What is in a file is not read, so a file saved with nothing changed is read
again, which costs one more reading of them.

### A dictionary file that cannot be read is left out (27i)

A person's own rules have been forgiven a broken file since section 37. Their
dictionary was not: one unclosed quotation mark, and `Pipeline.load` threw, the
sentence just spoken was lost, and what the app had to say about it was the notice of
section 41 that nobody could see. `DictionaryLoader.loadPersonal` reads the folder in
the same order, leaves out a file that cannot be used and says which, and the pipeline
carries that with what it already carried for rules. A problem now says its folder,
`dictionary/` or `rules/`, since a file of the same name may be in both.

### A key that is not an entry's stops the file (27j)

The decoder was the synthesised one, which passes over a key it does not know.
`not_preceded_by` for `notPrecededBy` loaded, the entry had no condition, and a word
guarded against being part of another was changed everywhere. A `match` that was
neither `exact` nor `phonetic` was taken for `exact`. Both are now faults, and the
message names the entry and offers the key that was meant when one is near:

```
$ sayingtype correct --user-dictionary-path own/dictionary --user-rules-path own/rules \
    -- "三號雞跟奧德賽"
warning: left out your own dictionary/machines.yaml: entry 1 under "machines" (三號機)
has the key "not_preceded_by", which is not one a dictionary entry has; did you mean
"notPrecededBy"?
warning: left out your own rules/mine.yaml: it is not a valid rule file: rule "x": its
pattern is not a regular expression that can be read: (
三號雞跟《奧德賽》
```

"Near" is the same letters whatever their capitals and whatever joins them, or within
a letter or two; a short key is allowed one, because `name` is two letters from `note`
and was not meant to be it.

The whole file is left out and not the one entry, as with rules. An entry used with
half of what it says is the fault this is about, and one rule for both folders is
easier to keep in mind: a file with a fault is not used until it is mended.

The shipped dictionaries have no such fault, which is a test. Neither have the four
files of the person who uses this, which were read with the new loader before anything
else was done.

### Being told

A file left out was a line at the top of the menu and in the settings, and nothing
else. With files read again between sentences that is not enough: somebody saves a
rule, says a sentence to try it, and the sentence goes in without it. So the first
sentence to go in after a file is newly left out says so in the indicator, for five
seconds, in place of the word of section 41, whatever the setting. A failure to insert
is not added to, and the telling is owed until a sentence goes in. The menu and its
dialog now speak of dictionary and rule files both, and say that mending the file is
enough.

### Tests, and what is not known

570 in 62 suites, from 552 in 60. Thirteen here: a broken dictionary file left out and
the rest used, both folders named, no folder, an unknown key with its entry and the key
that was meant, thirteen spellings near and far, an unknown `match`, every known key
still read, the shipped files clean; and the stamp seeing a file edited, saved again
at the same length, added, added under `projects/` and removed, not seeing files that
are not read, and the edited rule in force once the files are read again.

Not known: nobody has edited a file and then dictated. The app's part is five lines
that compare two stamps, and cannot be driven from here without pressing keys in
somebody's session. Its log says `a personal file changed; reading them again` when it
does, which is how to tell.


---

## 43. The system's recogniser: measured at last, and the long dictation it lost

2026-12-20. The person using the app chose the built-in engine in the settings and
reported two things in one morning. First, that it was as clear as Qwen3-ASR and broke
sentences less badly. Then, that it could not take a long sentence: past about fifteen
seconds, what came after was not written.

Neither could be looked at. The built-in engine had been dictated with and never
measured, for the reason section 22 gives and backlog 27c kept: macOS lets an
application ask for speech recognition and kills a bare executable that asks, so
`sayingtype bench`, `transcribe` and `live` all refused it.

### Running a command as the app

The commands are a library now, `SayingTypeCommands`, and two programs run them.
`sayingtype` runs all of them, as before. The app, started with `--command` as its
first argument, shows no menu, listens to no key, opens no microphone, runs one command
and ends:

    ./Scripts/as-app.sh bench --models apple-speech,qwen3-asr --details

which is `open -n -W --stdout … --stderr … build/SayingType.app --args --command …`.
Started that way by the system, the copy is the app as far as permissions go, and the
recogniser answers it.

**The app runs three commands and no others: `bench`, `transcribe` and `live`**
(`FileCommands`). All three read a recording their caller already has. The app holds
the microphone and Accessibility, and a command that listened, run like this, would
lend the app's microphone to whatever program started it. `listen` is answered with
`Unexpected argument`, which was tried.

Two things met on the way. In a `main.swift`, `await SayingType.main()` chose the
synchronous `main`, which refuses asynchronous commands, and the compiler said only
that nothing was awaited; the entry point is a type with `@main`, where the same call
is the asynchronous one. And `open` does not pass on how the program ended, so the
script always exits 0 and what was printed has to be read.

### What was lost, and why

Bench recordings of this person run together with pauses of room noise between them,
through `transcribe --via-samples`, which is the path the app takes:

| recording | said | written before | written now |
|---|---|---|---|
| five sentences, 1 s between, 29.7 s | 91 | 17 | 99 |
| eight sentences, 1 s between, 53.9 s | 148 | 18 | 164 |
| five sentences, 2 s between, 44.4 s | 106 | 29 | 108 |
| five sentences, 0.3 s between, 33.4 s | 119 | 19 | 100 |

Characters, marks not counted. What was written before was the last sentence each time
and nothing else. It was not the later part that went missing, as it seemed to the
person, but everything before the last pause.

What the recogniser reported for the first recording, with partial results off:

| result | from | to | characters | final |
|---|---|---|---|---|
| 1 | 1.92 s | 17.91 s | 62 | no |
| 2 | 19.59 s | 23.58 s | 23 | no |
| 3 | 26.01 s | 29.46 s | 18 | yes |

It answers in pieces, divided where the speaker stops, and reports each when it has
done with it. Only the last is final, and the final result holds the last piece alone.
The engine waited for the final result and took it for the answer. Anything said in one
breath came through whole, which is why the 25 short recordings would never have shown
it; anything with a pause the recogniser took for an ending lost all that came before.
The first piece here is sixteen seconds long, which is about where the person put it.

Three more things it does:

- With five seconds of silence after the last word, the last piece is reported twice,
  once not final and once final, with the same words and times.
- The pieces are not sentences. The same recording with four seconds of silence put
  before it was divided at 14.43 s and 27.54 s and not at 17.91 s and 23.58 s.
- No piece ends in a mark. Inside a piece there is a comma now and then and never a
  full stop.

A recording of room noise alone is not a result but an error, `kAFAssistantErrorDomain`
1110.

### What was done

`SpokenPieces`, in the engine's target with no Speech in it, keeps every result that is
final or carries the metadata the recogniser attaches to a finished piece, in the order
heard. **A piece that begins before the one before it had ended takes its place**, and
the place of any others it covers: that is the repeat at the end, and it would be a
final result holding everything, which this system does not send and earlier ones did.
The times are in the recording, so they can be compared; a quarter of a second of
overlap is allowed, pieces as measured being never less than a second and a half
apart. With no times, the same words twice running are written once and anything else
is kept, because text written twice can be deleted and text dropped cannot be got back.

Between two pieces goes a comma, unless the first ends in a mark already. A comma and
not a full stop: the recogniser divided at a pause, and a person pauses to think in
the middle of a sentence. An error after something was heard no longer takes it away.
Error 1110 is `TranscriptionError.emptyResult`, as silence is from the other engines.
The log has a line for each recognition, `recognised in 3 pieces, 105 characters`,
with no words in it.

### The three engines on one voice

The 25 recordings, Correct mode, each engine as the app runs it:

| | recognised | corrected | exact | median | slowest |
|---|---|---|---|---|---|
| built-in | 22.1% | 21.5% | 4 of 25 | 0.15 s | 0.36 s |
| Qwen3-ASR | 16.4% | 15.4% | 7 of 25 | 0.24 s | 0.45 s |
| Whisper large-v3-turbo | 15.8% | 15.0% | 2 of 25 | 0.83 s | 0.95 s |

The four long recordings, after the mending:

| | recognised | corrected | median |
|---|---|---|---|
| built-in | 23.3% | 22.6% | 0.74 s |
| Qwen3-ASR | 15.9% | 14.9% | 1.27 s |
| Whisper large-v3-turbo | 19.4% | 18.8% | 1.92 s |

The built-in recogniser is the quickest of the three and gets about four characters in
a hundred more wrong than Qwen3-ASR. Dividing each engine's wrong characters roughly,
by whether the stretch that differs has a Latin letter or a digit in it: 46 such and 75
in Chinese alone for the built-in, 19 and 65 for Qwen3-ASR, 22 and 65 for Whisper. On
Chinese it is a little behind; on English words and figures said inside Chinese it is
well behind. It is the one engine sent dictionary terms, thirty of them. Without them
it scored the same, 22.1% and 21.5%.

### Where sentences break

In the four long recordings the sentences as read have 15 commas and 23 full stops.

| | commas | full stops |
|---|---|---|
| built-in | 25, of which 16 are the joins | 0 |
| Qwen3-ASR | 23 | 22 |
| Whisper | 10 | 20 |

The built-in recogniser never writes a full stop, here or in any of the 25, and never
ends on a mark. Qwen3-ASR wrote 22 full stops, every one at the end of a sentence, of
the 23 there were to mark: on sentences read aloud it is right.

So the difference the person saw is there, and it is not that one engine breaks
sentences better. One marks the end of a sentence and the other never does. Speech
that is being thought of as it is said has pauses that sound like endings and are not,
and a thought said in several holds of the key ends in a full stop at every hold; text
with commas only has neither fault, and no sentence ends either.

### What is not known

- The person has not dictated with the mended engine. The measurements are of their
  recordings played to it.
- What a break looks like when Qwen3-ASR gets one wrong in their own speech. Sentences
  read aloud do not show it. The two candidates above are guesses; they have been
  asked. If it is the full stop at the end of every hold, that is a rule to offer
  (backlog 18h), not a reason to change engines.
- Whether a comma is the right join in speech with real hesitations in it.
- The built-in engine shows no words while a person speaks (backlog 13j). The person
  said the same morning that the words running past were a distraction, so part of
  what they liked may be that.

### Tests

583 in 63 suites, from 570 in 62. Thirteen in a new target, `AppleSpeechEngineTests`:
every piece kept, one piece unchanged, the repeat at the end written once, a piece
heard again replacing the first hearing, a final result that holds everything, a
quarter second of overlap still a new piece, no comma after a mark, an empty piece,
nothing heard, pieces without times, the words' times kept in order, a language written
with spaces, and the mark for a pause in three languages. The recogniser itself is in
none of them.

---

## 44. A full stop at the end of every hold

2026-12-20, the same morning as section 43, and what it led to. The built-in recogniser
never writes a full stop; Qwen3-ASR and Whisper close whatever they are given with one.
Said in one hold of the key, that is right. But this person's log has seven holds in
two and a half minutes into one text field: a message is said a piece at a time, each
piece ends in a full stop, and a piece let go of in the middle of a sentence ends in a
full stop the sentence had not got to. Offered a rule that leaves it off, they said to
build it. They have not said that this is what they meant by sentences breaking badly;
it is the part of it that could be found without hearing them speak.

### The rule

`punctuation.final-full-stop` in `rules/default.yaml`, with `enabled: false`: it is a
preference, and the first acceptance case ends in a full stop that must stay there for
whoever has not asked. It is switched on as the hesitation rule is (section 40): the
setting 句尾不加句號, `--enable-rule punctuation.final-full-stop`, or `enable:` in a
rule file of one's own, whose `disable:` still has the last word. (The setting has been
said the other way round since 2026-12-26: 句尾加句號, on until changed, and **off** is
this rule on. Section 55.)

It leaves off one full-width full stop standing at the very end, and that is all:

| heard | typed |
|---|---|
| 今天很好。明天也是。 | 今天很好。明天也是 |
| 我覺得可以. | 我覺得可以 |
| 你明天會來嗎？ | 你明天會來嗎？ |
| 然後。。。 | 然後。。。 |
| 他說「好。」 | 他說「好。」 |
| I think so. | I think so. |
| 。 | 。 |

Full stops inside stay, being where sentences ended. A question mark and an
exclamation mark say something a full stop does not. A run of full stops or an
ellipsis was meant. An English sentence keeps its period, which may belong to its last
word. Text that is only a full stop is left, by `unlessWholeText`, or nothing would be
typed. It runs after `punctuation.period`, so a half-width full stop is seen for what
it is, and after the hesitation rule, so 好，嗯。 with both asked for is 好.

What it takes is kept as a removal (section 40), so `--explain` prints
`。 -> (removed)` and `original` is still what was heard. In the history window it is
counted with the other marks and not listed: it is a mark and not a word, and listing
it on every sentence would bury what was decided about the sentence.

### Measured

Qwen3-ASR over the 25 recordings, then the text pipeline with this person's own
dictionary and rules, with the rule off and on:

| | ending in a full stop | the same but for that full stop |
|---|---|---|
| as typed today | 24 of 25 | |
| with the rule | 0 of 25 | 25 of 25 |

The 226 everyday sentences of section 33 through the rule alone: each that ends in one
full stop loses it and no other character changes, which is a test.

### What is not known

- Nobody has dictated with it on. The person's switch is off, as it is for everybody.
  Their app was set to Qwen3-ASR again by the end of the morning, which is the engine
  the rule is for; with the built-in recogniser it has nothing to do.
- Whether this is what they meant. If a break in their speech is a full stop in the
  middle of one hold, at a pause to think, this rule does not touch it and nothing
  here has measured it: Qwen3-ASR put no full stop at a silence inserted into a
  sentence that was read (section 34), which is not the same as a person hesitating.
- With it on, pieces said in separate holds meet with no mark between them at all,
  which is what the built-in recogniser gives too. Whether that reads well is theirs
  to say.

### Tests

593 in 64 suites, from 583 in 63. Eight for the rule: off until asked for, left off in
eight shapes, kept in fourteen, with the hesitation rule, on record and counted as a
mark, a second pass, a person's own files asking and refusing, and the everyday
sentences with the first acceptance case. Two for the setting: each switch asks for
its own rule and the pipeline is built again once, and the note says what is left
alone.

## 45. Nothing said was called a failure

2026-12-20, backlog 21b, at the user's word: 改成「沒有聽到內容」.

### What was wrong

Each engine says it heard nothing by throwing `TranscriptionError.emptyResult`, and
the controller answered every error alike, with 辨識失敗 in the indicator for three
seconds. Until section 41 the indicator was hidden in the same moment and nobody saw
it. Since then a key held by accident, or held while thinking of what to say, was told
that recognition had failed. It had not: there was nothing to recognise.

That all three engines do throw was run and not assumed. Two generated recordings of
three seconds, one of noise at the level of a quiet room (peak 0.0071 of full scale)
and one of zeros:

| | Qwen3-ASR | Whisper large-v3-turbo |
|---|---|---|
| noise of a room | `the engine returned no text` | `the engine returned no text` |
| no signal | `the engine returned no text` | `the engine returned no text` |

The built-in recogniser answered noise alone the same way in section 43.

The controller did have an explanation for a recording with no signal in it, that the
permission may be missing or the device muted. It was composed only when an engine
answered with empty text, and no engine does: each throws from inside itself. So a
microphone that gave nothing was told 辨識失敗 as well, and the explanation was never
reached.

### What it does now

`emptyResult` is caught by itself. The indicator says 沒有聽到內容 with the plain
glyph, for 1.5 s (`ResultPanel.remarkStay`), and is gone without rising. It is said
whatever 輸入完成時顯示提示 is set to, because there is no text and somebody may be
waiting for it. It is `Ending.remark`, beside the notice and the warning, and
`Outcome.ending` decides it, so it is tested as a value like the rest.

Nothing is kept of it. 顯示上一句的結果 goes on showing the last sentence there was,
which is what somebody opens it for, and the history has no entry. Other errors still
say 辨識失敗 for three seconds.

One kind of nothing is a fault and gets the panel's short form with its reason: a
recording with no signal in it, from a microphone the app has no permission for, or a
device that is muted or is the wrong one. Nothing here refuses to record without the
permission, so that recording arrives as any other does, with nothing in it.
`ResultPanel.Silence` is the recording's length and loudest sample and says which
kind it was; the reason it gives is the text the controller used to compose, and is
now reached.

### The level that counts as no signal

That text was chosen by the loudest sample being under 0.004. It only chose between
sentences then. Choosing between three words and a panel, it had to be looked at, and
it was too high. Over the 25 bench recordings, all from one display's microphone:

| peak of the quietest | least | median | most |
|---|---|---|---|
| quarter second | 0.0043 | 0.0048 | 0.0070 |
| half second | 0.0043 | 0.0056 | 0.0377 |

A room with nobody speaking in it was less than a tenth over the level at its
quietest, so a quieter moment, or a quieter microphone, would have told a person who
said nothing that their microphone might have no permission. It is 0.001 now
(`Silence.noSignal`).

With the sound that says when to speak switched on and played through loudspeakers,
no hold is anywhere near either level: it reaches the microphone at 0.039 to 0.046
(section 30).

Every time nothing is heard the log says how long and how loud, and no words:
`nothing was heard in 2.1 s, peak 0.0051`.

### What is not known

- Nobody has held the key and said nothing with this build. The decision and the
  reason are tested; the controller that acts on them has no tests, and nothing here
  presses a key.
- What a muted device gives, and what a microphone without permission gives. Zeros
  are expected of both and neither was measured: it means muting the microphone of
  the person at the machine, or taking the permission from their app.
- A microphone whose quiet room is under 0.001. It would get the panel, with a reason
  that is wrong for it.
- Somebody who spoke too quietly, or too far away, gets the same three words as
  somebody who said nothing. The log has the level; the screen does not.

### Tests

595 in 64 suites, from 593. One for the ending: a few words whatever the setting, the
panel only for a microphone that gave nothing, and a stay between the notice's and a
fault's. One for `Silence`: no signal, a quiet room at the level measured, faint,
ordinary and no recording at all. The file warning is not put on it. Two drawings,
`13-nothing-heard` and `result-7-microphone-silent`, were looked at.

## 46. The preview is off until asked for

2026-12-20, at the user's word, said twice in one day.

In the morning: the words running past while they spoke were a little in the way. They
were shown where the switch is and nothing was changed. In the evening, again, and with
the reason: seeing the text come out as they speak takes them out of what they are
saying. A wrong character goes past, they wonder what they said wrong, and they want
to say the word again. They had dictated with the built-in recogniser that morning,
which shows no preview, and that was the dictation they said broke up less.

A preview is right about a word a little later than it shows the word, by its making:
it is the engine's answer to a sentence that is not finished. Section 26 measured how
far behind it is, and section 34 a full stop it showed at every pause. What nothing
measured is what it costs a person to watch it, and the person has now said.

### What changed

One default. `AppSettings.showsLivePreview` is false until a person switches 說話時顯示文字
on, and a line under the switch says what it would show and that what is typed does
not depend on it. `LivePreview`, the engines and `sayingtype live` are as they were,
and while a person speaks the indicator shows the microphone's level as it does for
an engine that cannot preview.

Their own setting was never stored, so they have the new default from the next launch
with nothing of theirs written.

### What is not known

- Whether dictating without it is what they wanted in full. It is their request; they
  have not yet dictated with this build.
- Whether anybody would rather have it on. One person has dictated with this at all.

### Tests

596 in 64 suites, from 595. A first launch has it off, a choice to have it on is kept,
and one more for the line under the switch. The settings window was drawn and looked
at.

## 47. An indicator that can be seen through and moved

2026-12-20, at the user's word: the thing that shows while it listens should be
translucent, and movable, because it is not always wanted where it is.

### What it does

It can be dragged with the mouse while it is on screen, and stands there from then on,
after a relaunch too. `PanelPlace` is where: the middle of the bottom edge, as a share of
the free part of the screen. A share, because the indicator appears on whichever screen
the pointer is on; the middle of the bottom edge, because it has two widths and two
heights that are to stand in the same place. All of it is kept on the screen. A button
in the settings puts it back.

A slider in the settings says how much shows through, from none to 60%, 30% until it is
changed. With the system's Reduce Transparency on, nothing shows through.

A button in the settings shows the indicator for six seconds, or for as long as it is
held, and so does moving the slider. Outside a dictation there was no other way to have it
in front of one: after a sentence it is there for 0.8 s.

The result panel is as it was: it has buttons, and a reason to be read.

The price is that the indicator takes the mouse. A click that lands on it used to reach
the application underneath and no longer does.

### A press during a hold

With right Command held, a mouse button going down anywhere was a shortcut, and threw the
recording away. So taking hold of the indicator while dictating, which is when it is there
to be taken hold of, cost the sentence: the drag went on working, on a notice that said
已取消. Every test passed. It was found by reading the code, in a review by another session.

A press on the indicator is now no shortcut, before the half second and after it
(`ModifierHoldPolicy.mouseDown(onIndicator:)`): the indicator takes the press, so there is
nothing underneath that could have wanted a Command-click. A press anywhere else cancels, as
it did. `ModifierHoldMonitor` reads where a press fell for this and for nothing else.

### The whole panel faded, and its words with it

The first version set the window's opacity. Over a page of 14 point text the status line
could hardly be read at 30% and not at all at 60%: the page came up through the words as
much as through the panel. Now only the background fades, and the words keep their own
colour with a soft edge round them. The difference between the lightest and the darkest
point round the status line, over a white page:

| appearance | nothing shows through | 30% | 60% |
|---|---|---|---|
| dark | 0.15 | 0.62 | 0.80 |
| light | 0.41 | 0.80 | 0.81 |

Nothing of this was in the numbers the first test read. It was in the photographs.

### A panel that was on screen and not to be seen

The photographs also had no panel in them at 30% and 60%, where `isVisible` was true and
`alphaValue` what it had been set to. The window server had it at 0.0003 and narrower than
it should be: the system's own animation for a panel being taken away, still running on
one that had been shown again.

Eighteen orders of showing, hiding and showing again, five times each, six panels at a
time, each watched until the server had the right opacity for a third of a second:

| | right within 0.1 s | late |
|---|---|---|
| the system's animation, as it was | 0 of 90 | 90 of 90, by 0.15 to 0.31 s |
| no animation | 90 of 90 | 0 of 90 |

The animation holds the panel for about 0.28 s from the moment it is hidden, and what is
shown inside that time is seen when it ends. It was late and never lost. The indicator has
no such animation now (`animationBehavior`); it has its own way of leaving. The result
panel keeps it. A notice that is hidden and does not rise now goes at once, where the
system used to fade it.

An earlier run of the same experiment put 108 panels on screen together and lost some of
every kind, the control included. Those numbers were thrown away.

### What is not known

- The person who asked for it has moved it with a mouse and is content with it, and with how
  much shows through. Whether they moved it while dictating, and whether that sentence went
  in, they did not say. The tests call what the mouse would call, and send the window a press
  and a release; neither moves the pointer of the person at the machine.
- Whether the sentence survives a real drag with the key held. What a press on the
  indicator means is tested as a value, and which points are on it on the real screen; the
  event tap that joins the two is not.
- Whether a press on it leaves the keyboard where it was in every application. The panel
  cannot become key and does not activate, and the tests hold that for a press sent to the
  window, which is not the same as one that comes from the window server.
- More than one display. The arithmetic is tested; a drag from one to another is not.
- Whether 30% is the right amount to begin with.

### Tests

606 in 65 suites, from 596 in 64. `PanelPlaceTests`, five, for where a place falls on a
screen. Two for the settings. One for a press during a hold. Two on the real screen: a
drag, with the line of status changing under way, past a corner and taken away in the
middle; and the photographs, in both appearances, in which the panel has to be found and
its words have to stand out at least as much as on a panel that nothing shows through.

The test of the corners now photographs a panel that can be seen through as well. The
masked background is no longer the window's content view, which is the arrangement AppKit
promises the right shadow for, so that test is all that says the shadow is right.

### The black edge was the shadow, 2026-12-22

The person asked why the indicator had a black edge, and whether that was simply how it
is. It was the shadow the system draws for a window: darkest where it meets the window,
and round a background that shows through at 30% it reads as a dark line all the way
round. A drawing of the indicator has none, and the real window had it, which is what
pointed at the window. Tried once with the shadow off and photographed: the line was
gone, and so was any sense of the panel standing above the page. Shown both pictures,
the person chose no edge.

So the indicator is made with `FloatingPanel(hasShadow: false)`, and with it the word
that says a sentence went in, which is the same panel. The result panel keeps its
shadow. The on-screen test of the corners used to hold that the shadow went round them;
it now holds the shape without one: a point and a half inside each bottom corner of the
window's rectangle there is the page and nothing else, the middle of the bottom edge is
the panel, and a point and a half below it is the page again. In both of two runs. One
run of the on-screen suite failed twice on "nothing lost focus", in tests that do not
touch any of this: the person was at the machine and changed windows while it ran, and
the next run passed all nine. Those two tests cannot tell that apart from a panel that
took focus, which is worth knowing when they fail.

## 48. How long one recording may be

2026-12-20, at the user's word: the limit should be adjustable, up to five minutes.

A recording ended by itself at two minutes, on the reasoning that nobody dictates for that
long at once. One of theirs ran 124 s from the start to the insertion. What was said up to
the limit was typed, nothing said that the limit had been reached, and they went on
speaking with the key down into a microphone that was closed.

### What it does now

2, 3, 4 or 5 minutes, 2 until it is changed, read when a recording begins
(`RecordingLimit`). With 15 seconds left the start cue sounds twice and the indicator
counts down. At the limit a longer sound is played, what was said is recognised and typed
as before, and the indicator says that the limit was reached and that what came after was
not recorded, for five seconds and whatever the setting for notices. The sounds are played
whether or not the start cue is switched on: they are rare, and somebody looking at their
page sees nothing else.

The key may still be down at that moment, and its release means nothing. A second
recording is not begun by itself: whoever wants to go on lets go and presses again, and the
settings say so.

The time is counted from when the microphone is listening, and no longer from the press.

### Five minutes through each engine

Synthesised, 46 numbered sentences, so that one lost or written twice would show. One run
each with nothing else running, except Qwen3-ASR's five minutes, which were run twice:

| engine | 120 s | 300 s | peak memory, 300 s |
|---|---|---|---|
| Qwen3-ASR | 4.5 s | 11.2 s and 11.4 s | 4.2 GB, as at 120 s |
| Whisper large-v3-turbo | 5.9 s | 12.0 s | 2.1 GB |
| the system's | 3.5 s | 7.8 s | not measured |

None lost a sentence, wrote one twice or changed their order. The last, cut off by the end
of the file, was finished by Whisper in words nobody said, 昨天的一天 for 昨天的, and left
as it was by the other two.

So five minutes costs a wait of about eleven seconds with the default engine. The memory does
not grow, because a recording is recognised in stretches of at most a minute (section 25).
Those stretches are also joined with full stops (backlog 18f, mended in section 72), which
a recording of five minutes has at least four of.

### The warning is in the recording

Two of the start cue laid over the speech at 285 s, at the level a display's microphone
heard it (0.045, section 30) and at 0.2: Qwen3-ASR and Whisper each wrote, to the
character, what they wrote without it.

### The preview fell behind, and it was not the engine

`sayingtype live` over the five minutes. An attempt decodes ten seconds at most however
long the recording, so the delay should not have grown, and it did:

| minute | typically, before | at worst | typically, after | at worst |
|---|---|---|---|---|
| first | 0.46 s | 0.73 s | 0.36 s | 0.54 s |
| second | 0.77 s | 1.10 s | 0.42 s | 0.60 s |
| third | 1.10 s | 1.38 s | 0.48 s | 0.64 s |
| fourth | 1.40 s | 1.62 s | 0.55 s | 0.71 s |
| fifth | 1.66 s | 1.98 s | 0.59 s | 0.95 s |

It was the dictionary. Matching by sound compares every stretch of the text with every
form of every entry that asks for it, and worked out the syllables of both for each
comparison. Each is now worked out once (`PhoneticMatcher.Sound`):

| characters | before | after |
|---|---|---|
| 150 | 0.17 s | 0.04 s |
| 300 | 0.35 s | 0.08 s |
| 600 | 0.71 s | 0.15 s |
| 1,200 | 1.41 s | 0.29 s |

The app does this on its main thread, so five minutes of speech stopped everything for 1.4 s
before it was typed, and with the preview on, again at every attempt. The old and the new
build were given 129 texts, with the shipped files alone and with a person's own as well:
258 outputs with their explanations, none different.

### What is not known

- Nobody has reached a limit with this build, or heard the sounds. What is said and when is
  tested as values; the controller that acts on them has no tests.
- Whether two short sounds are noticed by somebody in the middle of a sentence, and
  whether 15 seconds is enough to finish one.
- A real voice for five minutes. The synthesised one does not tire, hesitate or turn away.
- The preview over five minutes with Whisper. Only Qwen3-ASR's was run.
- A machine with less memory than this one, which has 64 GB.

### Tests

613 in 66 suites, from 606 in 65. `RecordingLimitTests`, six: the choices, the countdown, the
line of status held and latched, that the countdown does not change the panel's width, what
is said at the end, and that the settings say what is lost. One for a stored limit that is
not offered. Three drawings, `14-near-the-limit` to `16-ended-by-the-limit`, were looked at.

## 49. Dictating with the mouse, hands free

2026-12-22, at the user's word. Holding right Command for the length of a sentence is, in
their words, not nimble, and they dictate a lot. They wanted to begin and end with the
hand already on the mouse, and not to hold anything while speaking. Their design, with
what they added and what they corrected along the way: hold the left button still for
three seconds; a ring by the pointer after 0.8 s; a sound at three; let go and the
recording begins and goes on with nothing held. To end it, the middle button clicked
twice, which they chose over holding the right button once they heard that a right press
opens a menu in most applications; a click on the indicator; Escape to discard. And a
drag that pauses must never begin anything.

### What it does

The setting 也可以用滑鼠開始聽寫, off until switched on, with 2 to 5 seconds to choose
and 3 until changed. Right Command and the chords are as they were, and work alongside it.

- **A press only counts while it has not moved.** `MouseHoldPolicy` gives the press up
  for good once the pointer has gone more than 3 points from where it went down before
  the threshold, so a drag that stops and waits, a file over a folder, a window at the
  edge of the screen, a scroll bar or a selection held still, never comes back to it. So
  does any key, modifier, other button or the wheel during the press, before the
  threshold. After it, a move is the application's drag and the recording goes on; see
  "Beginning at the threshold" below. A press with a modifier held, the
  second click of a double click, a press on SayingType's own windows, in the menu bar or
  in the Dock, and any press while something is being recorded, are never watched at all.
  The second click of a double click is known by the count the system puts on the event
  and, in case that says nothing, by coming within the double-click interval of the last
  release: it selects a word, which the dictation would be typed over.
- **Nothing is shown for an ordinary click.** The ring appears at 0.8 s, already a quarter
  full because it is a clock of the whole hold. At the threshold it goes and the
  recording begins, with the button still down; until the evening of 2026-12-22 it turned
  red and waited for the release. Not while the model is loading, and not while the last
  sentence is still being recognised: then the ring goes, the indicator says why, no
  sound plays, and that press is over. Let go before the threshold and the ring goes. It
  stands up and to the right of the pointer, takes no clicks and no focus, and is above
  menus.
- **The release is the application's.** Letting go, whenever it comes, is a click like any
  other and puts the cursor where the press was, which is where the text goes. It
  changes nothing about the recording.
- **One sound at the start**, the key's, played when the microphone listens. The
  microphone is asked for a second before the threshold, the way the key opens it when it
  goes down, and what it hears before the threshold is dropped. When it opens in under a
  second, as it does, it is listening at the threshold and the sound comes then; when it
  is still opening, the indicator says 啟動中… and the sound comes when it listens.
- **During the recording, the mouse is free.** Clicks go where they always go, and none
  ends or discards anything, where a click during a hold of the key throws the sentence
  away. The indicator shows the level, how long, and a stop symbol, in a panel a third as
  wide as the others, one width to the end; see "A shorter indicator" below. A line of
  status that changes in place no longer narrows the panel, for any recording.
- **The ways to end it.** Two presses of the middle button within the system's double-click
  interval, anywhere: what was said is typed. A click on the indicator, which is the only
  mouse way where there is no middle button; a drag still only moves it. Right Command
  held, or the chord, end it and type it as the next press of a latched chord does.
  Escape discards it. The limit applies as to any recording that goes on with nothing
  held.

### The middle button is withheld

A middle click pastes the selection in a terminal, closes a browser's tab and opens a
link, and two of them would do it twice. So for the length of a hands-free recording its
presses, releases and drags are kept from the applications by an active tap,
`MiddleButtonGate`, the first tap here that can drop events. Nothing withheld is sent on
later. It is made to fail open:

- it exists only while such a recording does, and asks for middle-button events only;
- it runs on a thread of its own, so a busy or stuck main thread does not hold the mouse
  up; its callback takes a lock, compares two numbers and returns;
- the main thread says it is alive four times a second, and after two seconds without it
  every event passes until the gate is gone, logged as `the middle button is let through
  again`;
- after the longest recording and thirty seconds more it lets everything through and takes
  itself down, whatever the app has said;
- the release of the second click comes after the recording has ended, and is withheld too,
  so that no application sees half a click; the gate goes once the button is up, or two
  seconds after.

If the system will not make the tap, the clicks are taken from the listening tap instead and
reach the application as well; the log says so. What the gate decides is a value,
`MiddleButtonGate.Ledger`, with six tests. The tap itself has none.

### What is read, and what is kept

`ModifierHoldMonitor` read where a mouse-down fell for one question, whether it was on the
indicator. `MouseHoldMonitor` reads more, on purpose: for every press and release, which
button; whether a modifier was held and the system's click count; during a press of the
left button only, where the pointer is, which is compared with where it went down, with
the screen's free area and with the app's own windows, and forgotten. For keys and the
wheel, only that one was touched. The key code is never read. Nothing is kept once the
press is over. The log says that a hold was long enough, that a recording was begun with
the mouse and how it ended, and never a position. Since the change below, where the
pointer is stops being read when the press begins a recording or comes to nothing.

### What is not known

Nothing here has been touched by a hand: neither of us presses anything in the session of
the person at the machine. Checked: the decisions in every order, as values (31 tests);
the ring on the real screen, that it takes no click and no focus and stands where it
should; a click on the indicator told from a drag; the drawings and the photographs. Not
checked, and for the person to try:

- that two middle clicks end the recording, the text arrives, and nothing happens in the
  application under the pointer: a terminal, a browser tab, a link;
- that the text arrives after a click on the indicator, in a native field and in an
  Electron one;
- that the click on release lands, and the text goes where it was pressed;
- that an ordinary click, a drag, a selection and a window being moved never show the
  ring; and that the drags that pause never begin one: a file held over a folder, a
  window held at the edge of the screen, a scroll bar or a window's edge held still, a
  selection drawn out and held;
- whether the system puts a click count on the events this tap sees, which only decides
  whether the second check is the one doing the work;
- that one sound is heard at the start, and not two;
- the middle button on a mouse that has one, and the indicator on a trackpad that has not.

### Tests

651 in 69 suites, from 613 in 66. `MouseHoldPolicyTests`, 25: the hold and when each
step comes, an ordinary click, a press let go of too soon, movement before and after the
ring, a slip within three points, five drags that stop and wait, movement found by the
poll, other input, a press not to be watched, the second click of a double click, lost
releases and a poll not believed, a second press without a release, that every press
that rang ends in a start or is abandoned, and the middle button during and outside a
recording. `MiddleButtonGateTests`, six. A suite for where the ring stands, two. One for
the indicator's lines in a recording begun with the mouse, which keep one width from the
first second to the last; two for the settings. Drawings `17-hands-free`,
`18-hands-free-near-the-limit`, `ring-1-appears` to `ring-3-let-go-now` and
`settings-3-mouse`, and the on-screen ring, were looked at.

### A first use, 2026-12-22

The person who asked for it switched it on in the build above and said it works. The
log of that half hour, which has no text and no position, holds two recordings begun
with the mouse. In both the microphone was opened a second before the hold was long
enough, as `prepare` means it to be, and was listening 17 ms and 0 ms after the release.
One was ended by a click on the indicator, 49 s in, and typed into a field that was
read back four seconds later. The other ended inside 19 s with no line at all, which is
what Escape left: discarding a recording wrote nothing to the log then. It does now;
see the next part.

Two clicks of the middle button were not in that log, and the person was asked. They
tried: three more recordings begun with the mouse were ended that way, 28 s, 14 s and
7 s in, and each was typed, one by a paste and two written and read back. No line says
the gate could not be made or let the button through, in five recordings. So the
withholding tap counts clicks on a real machine. **What the application under the
pointer did with those clicks the log cannot see**, and the person did not say; nor
has any drag in the list above been reported on. Those stay unknown.

### A shorter indicator, 2026-12-22

The person found the line too long, stretched and not pretty, and chose from three
sketches the level, the clock and a stop symbol at the end, `stop.circle.fill`, which
reads as a button. A click anywhere on the indicator still ends the recording and types
it, and a drag that begins on the symbol still only moves it. Near the limit the clock
gives way to 還剩 12 秒 beside the same symbol; while the microphone opens it says 啟動中…
over grey bars. The two clicks of the middle button and Escape are no longer written
there and still work; the settings say all three ways. The panel is 164 points, against
440 for the line it replaces: 還剩 15 秒 is its longest line, and every line from the
first second of five minutes to the last fits it, so it is one width throughout. Its
figures keep their width, so the clock does not shiver. With the words of the preview
switched on it is as wide as any recording that shows them. The key's indicator, held or
latched, is as it was. No tooltip: a panel that never becomes active cannot count on the
system to show one.

The sound at the threshold is played only when a recording can begin, and no longer while
the last sentence is being recognised.

What the log now says, never with a position or a word: that a recording was discarded,
by Escape, by a key or a click during the hold of the key, or by a change of model or of
trigger, and whether it was begun with the mouse; that one ended before the microphone was
listening, and how long after it was asked for; that one was too short to be speech; which
kind of failure kept the microphone from opening; and that the middle button was withheld,
and when it was given back how many times it went down meanwhile.

653 in 69 suites, from 651. The test of the long lines gave way to two: what the line
says at each second, and that every line of every limit fits the one width. One on the
real screen, in light and dark, near the limit and while the microphone opens, with a
click on the stop symbol and a drag begun on it. Drawings `17-hands-free`,
`18-hands-free-near-the-limit` and `19-hands-free-opening`, and the six photographs, were
looked at.

### Beginning at the threshold, 2026-12-22

The person held the left button past the ring, and nothing began until they let go. They
asked whether the wait could go, or whether there was a reason for it. There was one, told
to them in the other session: with the button still down, a move is a drag. They said to
change it all the same, on these terms, which are what was built:

1. The recording begins the moment the ring is full, with the button still down.
2. Letting go afterwards, whenever, changes nothing about the recording, and the release
   still reaches the application.
3. Once the recording has begun, moving with the button down does not end it. What was
   said is never thrown away by a move.
4. Before the threshold everything is as it was: movement past the slack, a key, a
   modifier, another button, the wheel and a following click all end the gesture for
   that press.

**The cost, known and accepted.** With the button still down, a move is a drag to the
application under the pointer: it selects from where the press was, and the dictation is
typed over the selection. Nothing prevents it. The left button is not withheld, and
`MiddleButtonGate` withholds the middle button and nothing more, as before. The person was
told to let go before moving, and that Command-Z in that application should bring back
what was selected; whether it does after an insertion written through Accessibility, in
each application, has not been tried. It also means that a press held still for the whole
threshold and then dragged, a scroll thumb or a title bar, now begins a recording that goes
on, where it used to be given up at the move. Escape discards it. The settings say to let
go before moving, and what a move does if one does not.

What changed:

- `MouseHoldPolicy` has no `armed` phase and no `arm` decision. The tick that reaches the
  threshold moves to `recording` and answers `start`. A release in `recording` was already
  nothing, and movement already counted only while the press had begun nothing; those two
  are what keep the recording going with the button down.
- **A recording that cannot begin at the threshold is not begun later in the same
  press.** The controller refuses, the monitor calls `reset`, and the policy is idle for
  the rest of that press: the release, a move and the ticks all mean nothing, whatever
  becomes ready meanwhile.
- **The time of the release is kept by the policy now** (`lastRelease`,
  `isFollowingClick(clickState:at:doubleClick:)`), for every release, the late one of the
  press that began a recording too, so the next press is told a following click or not as
  any other is. It was the monitor's, and untested.
- **Two middle clicks with the left button still down end it and type it**, as at any
  other time in the recording.
- **The sound is the key's.** It used to be played at the threshold, with a half-second
  rule against a second one when the microphone listened at the release. Now `listen`
  plays it, as for the key: at the threshold when the microphone is already open, and when
  it opens otherwise. It is in the recording, as the key's always has been; section 30
  found that changed nothing either engine wrote.
- **The ring has no armed look.** It fills, and goes as the indicator appears. Drawing
  `ring-3-let-go-now` is `ring-3-full`, and the on-screen test no longer photographs a
  red ring.
- **Where the pointer is stops being read once the press has begun a recording**, or come
  to nothing: the tap reads it for a press only when one may begin, and for a drag only
  while the press has begun nothing. The log never has a position, as before.
- The indicator may appear under the pointer with the button still down. The window
  server sends a press's drags and release to the window that took the press, and the
  indicator counts a click only after a press on itself (`FloatingPanel.letGo` needs the
  grip a mouse-down there takes), so the release of the press that began the recording
  cannot end it. Reasoned from the code and from how AppKit routes a press; not tried on
  the screen.

Tests: 685 in 73 suites, from 679. `MouseHoldPolicyTests` has 31, from 25: the threshold
begins with the button down; a release after it, however late, is nothing; movement, a key
and the poll after it are nothing and the recording goes on; a press held still past the
threshold and then dragged has begun one; a recording that cannot begin gives that press
up for good, and the next press is ordinary; the late release tells the next press apart;
two middle clicks with the left button down end it. The drags that pause now all move
before the threshold, the last of them at 2.95 s, and the tests that held that a move or a
key after the threshold gave the press up hold it just before. The settings note is held
to say that it begins without the release, to let go before moving, and Command-Z.
Drawings `ring-3-full` and `settings-3-mouse` were looked at.

Not known, and for the person to try: that the recording begins at the ring with the
button down and the release then does nothing to it; that the text goes where the press
was, after a release that came late; that letting go over the indicator, when it has
appeared under the pointer, does not end the recording; what a drag after the start does
in the application, and whether Command-Z there brings back the selection; and what an
insertion does when the recording is ended by the middle button while the left is still
held down.

### A first use of the threshold start, 2026-12-23

The person tried it that evening and the next morning and said it works. The log has six
recordings begun at the threshold, each `the mouse was held still long enough` followed
in the same second by `a recording was begun with the mouse`, listening between 0 and
25 ms later. Four were spoken into and typed, one ended by two clicks of the middle
button and three on the indicator. The last two were 1.7 s and 3.7 s long, ended on the
indicator with nothing heard: a person trying whether it begins and ending it at once
would look like that, and so would a release that ended the recording when the indicator
appeared under the pointer, which the code says cannot happen. The log cannot tell the
two apart, so they were asked, and said they had ended both themselves. No line says
the gate let the middle button through.
Still not reported: what a drag after the start does in an application, and whether
Command-Z there brings back what was typed over.

## 50. Keeping what was dictated, and counting it

2026-12-22, at the user's word. They do not want to build the dictionary by noticing each
mistake as it goes past, and asked whether the history could be used to retrain: how they
speak, which words come up and how often. Retraining the model is not on the table: no
audio is kept, it would want hours of paired recordings, and the model is 2.5 GB. What
they agreed to instead is to keep the history on this machine and count it, so that
entries are proposed and they only say yes. Their example was 程式 and 城市, which sound
the same and are told apart only by what stands round them. **They decided that what they
dictate may be stored on this machine's disk**; until now nothing ever was.

### What is kept

The setting 在這台 Mac 上保留聽寫的句子, in a section of its own, **off until a person
switches it on**. `HistoryKeeper` is the one place that asks it before anything is
written, and a test holds it there: with it off, a sentence offered to be kept leaves no
file and no folder.

- **Where:** `~/Library/Application Support/SayingType/history/history.jsonl`, through
  `UserLocations.historyDirectory`. The folder is 0700 and the file 0600, as
  `TaughtTerms` writes its file.
- **What:** one line of JSON per sentence (`KeptSentence`): when, what was typed, what the
  engine wrote, whether it reached the cursor, the engine, the mode and the profile, and
  the annotated result, which is what the history window needs to show the sentence
  again. No audio, and not the application it was typed into.
- **How:** appended on a queue of its own (`HistoryStore`); the main thread builds the
  value and hands it over. A line that cannot be read costs that sentence and no other;
  the file is then named in the settings, with how many lines were left out, and
  dictation goes on. Nothing already written is rewritten to add a line.
- **How much:** one sentence of 31 characters, through an engine that writes Simplified
  and with every edit recorded, took 2,368 bytes: most of it the record of each
  character converted. By that measure a five-minute dictation is tens of kilobytes. So
  the cap is two: the newest 20,000 sentences and no more than 50 MB. When either is
  passed by a tenth, the oldest are let go in one rewrite that replaces the file whole.
  At a heavy hundred sentences a day, 20,000 is more than half a year.
- **After a relaunch** the newest hundred are put back in the history window and the
  menu, behind any said since. Switched on during a session, what was kept before goes
  behind this session's sentences. A sentence already in the list is known by its date,
  so **dates are written as the system keeps them**, seconds since 2001 to the last
  digit, and not as ISO 8601. The review found that with ISO's whole seconds a
  sentence's own line read back a fraction older than it, and was put in the list a
  second time after keeping was switched on, off and on in one session.
- **Switched off**, nothing more is kept and nothing is deleted; the settings say so, and
  say how much is still there. **全部刪除…** asks once and deletes the file, the folder
  if it is empty, and the list in the history window. 清除歷史記錄 in the menu and the
  window empties the list and leaves the file, which the settings also say.
- **The log** has counts and never a word: how many were put back, how many lines could
  not be read, that a sentence could not be kept with the error's domain and code, that
  everything was deleted.

### What is counted

`sayingtype words` reads the file and prints a report, to the terminal and nowhere else.
**It proposes and writes nothing**: no dictionary or rule file is touched. Adding what a
person agrees to is done with `sayingtype teach` or in their own dictionary. It reads
their dictionary, shipped and their own, to know what is in it already;
`--no-user-dictionary` leaves their own out. The counting is `UsageReport` in the core,
text in and a report out, tested with invented sentences.

It reads what was typed, which is after the dictionary: what the dictionary already puts
right is not there to find, and what is left is what it does not know yet.

- **The words used most.** Chinese has no spaces, so words are what the system's own
  segmenter (`CFStringTokenizer`, zh_TW) says they are, two Han characters or more.
  English words apart, counted whatever their capitals.
- **Runs that come back together and are not one word to the segmenter.** It splits a
  name it does not know into single characters, 葛|羅|瑞|亞, so two to four whole words
  side by side, three to eight characters, that recur are listed: names and terms the
  dictionary may want. A run that begins or ends on a one-character function word or
  measure word is a phrase round a word (這座城市 gave 座城市) and is left out, as is
  one inside a longer run that comes up nearly as often, and what the dictionary has.
- **Words that sound the same and are written otherwise:** words whose syllables are the
  same, tones aside, by `Pinyin`, each spelling with its count and up to three pieces of
  the newest sentences it was in.
- **Runs that sound like a dictionary term, or like one of the person's frequent words,
  and are written otherwise.** Three syllables or more by `PhoneticMatcher` at its
  candidate threshold, 0.78; two syllables only when onsets and rhymes are the same,
  because two-syllable terms collide with ordinary words. A run must begin and end where
  the segmenter's words do: 程式明, from 新的程式明天上線, scored 0.78 against 程式碼
  and is nobody's word. Frequent words are those used five times or more, three
  characters or longer, the two hundred most used; one is proposed only over a run used
  less often. Whether what was written is itself an ordinary word is said beside it.
- **What the dictionary and the rules changed most**, from each sentence's record, with
  conversion, punctuation and spacing counted on one line, what was offered and not done,
  and how many sentences changed with no record kept.

Comparing every run with every term would take minutes over a year. Each syllable is
first reduced to a class, its onset and its rhyme each standing for every one it can be
confused with (`SoundClass`), and a run is compared only with terms whose classes it
shares, all of them or all but one. A run unlike a term in two syllables' classes is not
looked at; at the threshold it could at most have scored just over the line.

The report from the invented sentences in `UsageReportTests`, with the shipped dictionary:

```
念起來一樣、寫法不同的詞（看前後文，可能有聽錯的）
  程式 5／城市 2
    程式：「新的【程式】明天上線」 「我把【程式】交出去了」 「【程式】裡面有一個錯」
    城市：「我喜歡這座【城市】」 「這座【城市】晚上很安靜」

念起來像字典裡的詞、寫法卻不同
  城市 2 次，像「程式」（programming）；它本身也是常見的詞
  數億 1 次，像「鼠疫」（books）；它本身也是常見的詞

念起來像你常說的詞、寫法卻不同
  資料褲 1 次，像你說過 6 次的「資料庫」
```

### How long it takes

Generated text, which is the hard case: every word drawn from one small vocabulary, so a
great many runs sound like a great many others. With the shipped dictionary and 300
invented terms:

| sentences | characters | release build | debug build |
|---|---|---|---|
| 2,000 | 59,390 | 0.85 s | |
| 20,000 | 610,462 | 8.4 s | 17.4 s |

About half is the segmenter. Run it as `swift run -c release sayingtype words` once there
is much to count.

### What is not known

- Nobody has switched keeping on, and the report has never been run on a real history.
  What it finds in somebody's speech, and how much of it is noise, is the question.
- `Pinyin` takes one reading per character. A word read otherwise is grouped by the wrong
  sound, which can join two words that do not sound alike or miss two that do.
- How the segmenter divides what a person says decides the words and the runs; it was
  looked at on a handful of invented sentences.
- Reading the file to say how much is kept, at launch, reads it whole on the store's
  queue; at 50 MB that has not been timed.

### Tests

679 in 73 suites, from 653 in 69. `HistoryStoreTests`, eleven: a sentence round trip with
its result and its date to the last digit, appending and reading the newest, a line break inside a sentence, the
permissions, a line that cannot be read, a file that cannot be read, nothing kept, the cap
by count and by size, deleting, and a store never asked to keep writing nothing. Two for
putting kept sentences back: behind the session's, and a sentence of this session read
back not put in twice, which fails with ISO 8601 dates. Every invented date has a
fraction of a second. `UsageReportTests`, nine.
`HistoryKeeperTests`, three: nothing written with keeping off and each sentence with it
on, deleting whatever the setting, and restoring only while it is on. One for the wording
of the setting, and the first-launch and relaunch tests carry it. The drawing
`settings-4-history` was looked at.

## 53. Digits said one by one, written as figures

2026-12-25, at the user's word. This is section 53 and not 51 because 51 and 52 are
taken on the `ios` branch, by the phone's first build and by what a keyboard is allowed
to do; numbered otherwise the two would collide when that branch is merged.

They read an error code aloud and got ten Chinese numerals, 二零零三三二九三九六, and
asked whether a run of digits could be written as figures. They were shown a table of
what would change and what would not, agreed to it, and set the shortest run at four.
Quantities, 二十三 to 23, they were told are not part of it.

### What the engines write

Fifteen invented sentences, each said once by the system's voice (`say -v Meijia`),
through each engine with nothing sent to it and nothing done afterwards but script
conversion. One voice and it is not a person's, so this says which way each engine
leans and not how often:

| | sentences with a figure in what was written |
|---|---|
| Qwen3-ASR | 0 of 15 |
| Whisper large-v3-turbo | 13 of 15 |

Qwen3-ASR wrote every digit as a Chinese numeral, in one unbroken run, including a
telephone number said in three groups. Whisper wrote figures by itself, and quantities
too: 23個, 12月31日, 3.14159. The two it left were 星期一二三四五 and 三三兩兩. So the
rule is for the default engine, and has next to nothing to do after Whisper. The
built-in recogniser was not run.

One thing Qwen3-ASR did that matters to the rule: a list said without a pause,
星期一二三四五, it wrote with a mark between each, 星期一、二、三、四、五, which is no
run at all.

### The rule

`numbers.spoken-digits` in `rules/default.yaml`, with `enabled: false`: 二零二六 is not
wrong, and which is wanted is a preference. It is switched on as the other two are
(sections 40 and 44): the setting 一串數字寫成阿拉伯數字, `--enable-rule
numbers.spoken-digits`, or `enable:` in a rule file of one's own, whose `disable:`
still has the last word.

| heard | typed |
|---|---|
| 錯誤碼是二零零三三二九三九六 | 錯誤碼是2003329396 |
| 二零二六年 | 2026年 |
| 零九一二三四五六七八 | 0912345678 |
| 二〇二六年 | 2026年 |
| 二零二六年十二月二十五日 | 2026年十二月二十五日 |
| 一零一, 九二一, 二二八, 一二三木頭人 | as heard |
| 二十三, 三百五十, 一五一十, 三三兩兩 | as heard |
| 一二三四五六七八九十 | as heard |
| 圓周率是三點一四一五九 | as heard |
| 型號是一二三四A | 型號是 1234A |

**A run is four or more of 零〇一二三四五六七八九 and nothing else, and it is the whole
stretch of numerals that is judged.** One with 十百千萬億兆 or 兩 anywhere in it, or
touching it, is a quantity or a saying, and nothing in it changes: counting to ten is
not nine digits and a ten.

**A run across 點 from a number is left**, which is the one case the design did not
settle: 三點一四一五九 would have come out 三點14159. It stops a change and makes none.
點 with nothing numeral before it is a word like any other, so 重點二零二六年 is
重點2026年. The cost is a sentence such as 第三點二零二六年, where 點 is a word and a
numeral happens to stand before it: left as heard.

**A run that touches a figure already written is left**, half-width or full-width, on
either side. The review found it: A1二零二六 came out A12026, the figures written
running on from the one that was there into a number nobody said. Like the one for 點
it stops a change and makes none. A letter beside a run is no figure: A二零二六B is
A2026B.

**In both of those guards a figure one space off counts as beside the run**, and that
is for a second reading and not for the first. Mending the fault above showed another
that had been there since the guard for 點 was written. The spacing rules run after
this one and put a space between a word with a letter in it and the Chinese after it:
A1二零二六 is left by this rule and comes out A1 二零二六, and read again the run has
a space before it and not a figure, so the second pass wrote A1 2026. The same with
A3點一四一五, 二零二六1A and 一二三四點5A, four of six such strings tried. Whatever
is left on a first reading is now left on a second. A test makes four thousand strings
out of runs, short runs, 十, 兩, 點, figures of both widths, letters, spaces and marks,
and holds that a second pass of all the rules changes none of them; the same over three
hundred thousand from another start, run once, found none either.

A dictionary term is never opened, and a stretch that reaches into one is left whole:
the engine refuses the edit, as it does any rule's.

It stands after the punctuation rules and before the spacing rules. After, so that a
half-width comma between two runs is still between Chinese characters when the comma
rules look: 一九九九,二零二六. is 1999，2026。 Before, so that the spacing rules see
figures: 一二三四A is set off as 1234A is when an engine wrote the figures itself, and
a bare number gets no space, which is how one is left today.

### What it takes in the rule file

A rule was a pattern and one replacement, and no template can give each character of a
match a figure of its own. `translate` is the addition: in place of `replace`, a table
from one character to what it is written as, and a character with no entry stays. The
schema only grew. `RuleEngine.change` still takes away what the match and what is
written share at either end, so a rule that matches 第１２３號 to write the figures
half-width records only the figures as its work. `RuleLoader.fault` refuses a rule with
both a `replace` and a `translate`, an empty table, and a key that is not one
character, which would never be met in a text read a character at a time and would do
nothing without a word. Usable from a person's own rule file, and tested from one.

In the history window the change is listed, 二零零三三二九三九六 to 2003329396, and
not counted with the marks: it is how something a person said is written, and they
should see it.

### Measured

| what | sentences | changed by the rule |
|---|---|---|
| `Tests/Fixtures/script/everyday-sentences.txt`, through the whole pipeline | 212 | 0 |
| the 25 recordings through Qwen3-ASR, with this person's dictionary and rules | 25 | 0 |
| the fifteen synthesised sentences as Qwen3-ASR wrote them | 15 | 10 |

The first two say that the rule leaves alone what it should, and nothing about what it
writes: neither has a run in it. Of the 212, 39 have a Chinese numeral and none has
four digit characters together. Of the 25 as typed today, 12 have a numeral, 2 have
十百千萬億兆 or 兩, 1 has two or three digit characters standing alone, none has four.
The score is the same to the digit with the rule on and off, 15.4% of characters wrong
and 7 of 25 exact.

The fifteen are where it writes, and where what it writes can be judged:

| said | Qwen3-ASR, then the rule |
|---|---|
| 錯誤碼是二零零三三二九三九六 | 錯誤碼是2003329396。 |
| 我的電話是零九一二三四五六七八 | 我的電話是0912345678。 |
| 這是二零二六年的計畫 | 這是2026年的計劃。 |
| 驗證碼是四七一九 | 驗證碼是4719。 |
| 訂單編號是七七八八五五六六 | 訂單編號是77885566。 |
| 密碼是一二三四 | 密碼是1234。 |
| 一九九九年十二月三十一號 | 1999年十二月三十一號。 |
| 電話是零九一二，三四五，六七八 | 電話是0912345678。 |
| 倒數五四三二一 | 倒數：54321。 |
| 大概準備得七七八八了 | 大概準備得7788了。 |
| 房間號碼是一零一 | as heard |
| 我有二十三個蘋果 | as heard |
| 圓周率是三點一四一五九 | as heard |
| 星期一二三四五都要上班 | as heard, with the marks the engine put in |
| 他們三三兩兩地走過來 | as heard |

### What it writes that a person may not want

Found by thinking of them and by the last two written rows above, and shown to nobody
yet. The rule cannot tell any of these from a code, and no guard was built for them,
because each guard would also refuse a code that looks the same:

- **Counting, up or down.** 倒數五四三二一 is 倒數54321, and 一二三四 said as a beat
  is 1234. Leaving alone every run that only counts would also leave 密碼是一二三四,
  which is the first thing a person trying the switch is likely to say.
- **A saying made only of digits.** 七七八八, of something nearly done, is 7788, and
  三三五五 would be 3355. OpenCC's 49,270 phrases have no entry with four digit
  characters together, so nothing shipped here lists such words. A person keeps one by
  making it a dictionary term, which the rule will not open; then the same four said
  as a code stay too.
- **A list said without a pause**, 第一二三四五章, is 第12345章. Qwen3-ASR put marks
  into the one such list it was given, which is one sentence by one voice.
- **A number said in groups**, where the engine writes the pauses: 零九一二，三四五，
  六七八 would be 0912，三四五，六七八, the first group in figures and the others not.
  The engine wrote the one it was given as a single run.
- **Two numbers in a sentence, one short**: 一零二四乘七六八 is 1024乘七六八.

### What is not known

- Nobody has dictated with it on. The switch is off for everybody, this person
  included.
- How a person's own voice has its digits written. The fifteen were one synthetic
  voice, each said once; whether Qwen3-ASR writes a comma into a telephone number that
  a person says in groups is exactly what that cannot show.
- What the built-in recogniser writes for digits was not run.
- 么 for one and 洞 for nought, as some say them in a telephone number, are not in the
  table.

### Tests

711 in 75 suites, from 685 in 73. `SpokenDigitsRuleTests`, sixteen: off until asked
for, written in nine shapes, left when short in eight, left in a stretch with a
quantity's character in ten, left across 點 in five and written after a 點 that is a
word, left beside a written figure in four, a dictionary term and a stretch reaching
into one, its place among the marks and
the spacing, on record and listed, a second pass, a second pass where the spacing rules
moved what stood beside a run in six, and over four thousand made strings, with the
other two rules, a person's
own files asking and refusing, and the everyday sentences with the first acceptance
case. `TranslateRuleTests`, nine: each character by its entry and only the changed ones
recorded, with a literal, a match with nothing in the table, a dictionary term, from a
file, as a person's own rule after the shipped ones, four faults, a rule with neither,
and a rule that deletes with an empty `replace` as before. One for the wording of the
setting, and the first-launch, relaunch and each-switch tests carry it. The drawings
`settings-4-history`, given the height the new switch took from it, and
`settings-5-digits`, with the switch on, were looked at.

## 55. The settings window, with its explanations closed

2026-12-26, at the user's word. This is section 55 and not 54 because 54 is taken on
the `ios` branch, as 51 and 52 are.

They said the settings on the Mac had too many words in them and that things were hard
to find; that 句尾不加句號 should be said the positive way, 句尾加句號, a switch that is
on or off; and that an explanation should be something to press: press the mark and
the explanation grows out below.

### What was in view

On a first launch the window had ten explanations in view, one under nearly every
setting, each a row of its own behind an ⓘ that was a picture and did nothing. An
eleventh appeared when 輸入完成時顯示提示 was switched off. The window is 720 points tall
and its form scrolls. Only one of the old drawings was tall enough to show where the
form ended, the one with keeping switched on: 1,786 points of form.

### What it does now

- **Every explanation is closed when the window opens.** The ⓘ stands on the setting's
  own row, after its name, and is a button. Pressed, the explanation opens under the
  setting; pressed again, it closes. One open closes no other.
- **Nothing about it is saved.** Which are open is in `SettingsNotes`, which the window
  owns. The window is kept when it is closed, so what was open in it would have been
  too: `SettingsWindow.opens(alreadyShowing:)` empties it each time the window opens,
  and leaves it when 設定… is chosen while the window is already on the screen, which
  would otherwise shut what somebody was reading.
- **The five warnings are not explanations and are always in view**: the key waiting
  for the Accessibility permission, the mouse waiting for it, a chosen microphone that
  is not connected, the preview switched on with a model too slow for it, and a history
  file that could not be read. The lines under each section are as they were. Four of
  them were warnings before. The fifth, 目前的模型不夠快，說話時不會顯示文字, was an
  explanation and went behind its mark with the rest, until the review: a switch that
  is on and doing nothing is a thing to be told, not to go looking for
  (`SettingsView.previewWarning`).
- **A setting and its explanation are one row to the form**, so no line is drawn
  between them. As separate rows the explanation stood between two lines and belonged
  to neither.
- **The mark is outside the switch.** A switch that is disabled disables whatever is in
  its label, and the three rule switches are disabled in "Raw", which is when their
  explanation, 「原樣」不套用規則，這個選項不會作用, is the thing wanted. So the row is a
  name, the mark, and a switch with no label of its own, named for the setting to a
  screen reader; the name is greyed by hand.
- The mark is the outline `info.circle` in the secondary colour while closed and the
  filled one in the accent colour while open. It takes a press over 22 by 16 points,
  no taller than its line: at 20 points tall the ten rows with a mark were 36 points
  taller between them than rows without, 1,249 points of form against 1,213.
- It opens over 0.18 s, and at once with Reduce Motion.
- Two switches have something to say only some of the time and a mark only then.
  說話時顯示文字 says what it offers while off and has nothing to explain while on;
  with a model that cannot, its warning stands under it. 輸入完成時顯示提示 says
  something only while off.

With keeping on and everything closed the form is 1,254 points, from 1,786. As the
window opens on a first launch it is 1,213, and with all eleven open 1,600.

### 句尾加句號

The switch shows what is saved, turned round. Nothing new is saved:
`AppSettings.endsWithFullStop` is `dropsFinalFullStop` read and written the other way,
so the key, the rule's identifier, and a choice made before the wording changed all
keep their sense.

| saved as `rules.fullstop.drop` | `punctuation.final-full-stop` | 句尾加句號 shows |
|---|---|---|
| nothing, a first launch | off | on |
| false | off | on |
| true, chosen before today | on | off |

**The window's switch off is the rule on.** `--enable-rule`, `enable:` in a rule file
and the rule's own description in `rules/default.yaml` say it as they did.

What it says, on: 句尾的句號照辨識引擎寫的留著。有些引擎每次放開按鍵都會補上句號，一段話
分幾次講就成了好幾句；關掉後，最後那個句號不會打出來。Apple 內建的辨識本來就不寫句號，
打開也不會替它補。 Off: 每次聽寫最後的句號不會打出來，例如「我覺得可以。」會打成
「我覺得可以」。中間的句號、問號和驚嘆號都留著。

Two things the positive wording brings with it, neither changed here:

- **On adds nothing.** The name says 加, and on is the engine's own full stop left
  where it is. The built-in recogniser writes none (section 43) and none is written
  for it. The explanation says so; the name does not.
- In "Raw" the switch is greyed out and still shows what is saved turned round, so a
  person who switched it off sees it off while no rule runs and the engine's full stop
  is typed.

### The drawings

`SAYINGTYPE_SNAPSHOTS` with `--filter settingsWindow`, eleven drawings where there were
six. Each now holds the whole form with a little of the window after it; the heights
are fixed in the test.

| drawing | height was | is | what was seen |
|---|---|---|---|
| `settings-1-ready`, dark and light | 960 | 1,240 | as it opens: no explanation, a mark on ten rows, none on 輸入完成時顯示提示, every row the same height |
| `settings-2-troubles` | 1,220 | 1,480 | nothing open, and the key's warning, the microphone's, the slow model's under the preview switched on, and the two files that could not be read all in view |
| `settings-3-mouse` | 1,060 | 1,360 | the mouse on and its explanation open, above 按住左鍵幾秒開始 |
| `settings-4-history` | 1,880 | 1,340 | keeping on, its explanation open, 已保留 and the button under it |
| `settings-5-digits` | 1,500 | 1,300 | the digits switch on and its explanation open |
| `settings-6-full-stop-on` | new | 1,300 | 句尾加句號 on, the words above for on |
| `settings-6-full-stop-off` | new | 1,280 | off, the words for off |
| `settings-7-all-open`, dark and light | new | 1,640 | all eleven open, each under its own setting with no line between |
| `settings-8-raw` | new | 1,260 | "Raw": three names and switches greyed, their marks not, one open |

The old drawings were of a form longer than they were, all but the fourth, so four
of the five showed its upper part only.

### On the screen

The settings window is not among the on-screen tests, which show the indicator, the
ring, the result and the history window. Its real window is 520 by 720, not resizable,
with the form scrolling inside, so an explanation that opens cannot change its size.
Nothing of this was put on the screen. The on-screen tests were run once together with
the tests below, because those set an attribute on the application while they read:
fourteen in two suites passed.

### Read as a screen reader is told it

`SettingsTreeTests` puts the view in a window that is never shown and reads what it
hands to an assistive application, inside the process. SwiftUI builds that only when
something is listening, and the one way found to make it is the attribute a screen
reader sets on an application, `AXEnhancedUserInterface`, through the method AppKit
deprecated in macOS 10.10, called by name so the build has no warning. Neither is
documented to do this. `AXManualAccessibility` did not. The attribute is put back
after each reading, and where a system hands nothing over the suite is skipped.

What it read, on this machine:

- Each mark is a button named for its setting, 「句尾加句號」的說明, with the value
  已收合 or 已展開. The switch beside it is named 句尾加句號.
- Pressing the mark, by the method a screen reader's press ends in, opens the
  explanation between that setting's switch and the next setting's name, and pressing
  again closes it.
- In "Raw" the three switches are not enabled and their three marks are, and open.
- With a key that cannot be watched, a microphone that is not connected and the
  preview on with a model too slow for it, all three warnings are read with no
  explanation open, and the preview has no mark. With a model that can, or with the
  switch off, the third is gone.

These five were written after the code. They were seen to fail by breaking the row two
ways at once, the whole row disabled with its switch and the switch bound to what is
saved: thirteen expectations in two tests.

### What is not known

- **Nobody has pressed a mark**, with a mouse or with a key. The press in the tests is
  a method called on a view that is not on the screen.
- VoiceOver has not been run. What it says aloud for a name and a value was not heard.
- The mark is a button like any other, so the Tab key reaches it only with keyboard
  navigation switched on in the system's settings, as with every switch in the window.
  That was not tried.
- The opening has not been seen to move: the drawings are still.
- The app was not built or opened with this. That the real window closes its
  explanations when it is opened again is held as `opens(alreadyShowing:)` and the one
  line in `show()` that calls it, and showing the window in a test would take the
  keyboard from whoever is at the machine.
- Whether the machine that runs CI hands the tree over, or skips those five.
- Whether fewer words is what makes things easy to find. The settings are in the order
  they were.

### Left where it was

Nothing was moved but one line: the mouse's explanation opens under its switch, above
the seconds, where it used to stand below them. These looked out of place once the
explanations were closed, and were not touched:

- The mouse's explanation is the only place the window says how a recording begun
  with the mouse is ended, and to let go before moving. Behind a mark too.
- The microphone's row showed its explanation or its warning, never both. The mark is
  there in both cases now and the warning stands under the row.
- 輸入完成時顯示提示 gains a mark when it is switched off and loses it when on.

### Tests

721 in 76 suites, from 711 in 75; the interface's are 88 in 11, from 78 in 10. Written
first and seen not to compile, for want of `endsWithFullStop`, `SettingsNotes` and
`fullStopNote(ends:mode:)`: the switch against what is saved both ways with each change
announced once, a choice saved before today read as it was and nothing written by
reading it, the words for on, off and "Raw", explanations closed until asked for and
closed together, and each mark named for its setting. One more, written with the
code, for what the window does to them as it opens. The first-launch and relaunch
tests carry the switch. The slow model's warning was written test first in the review:
the test of the preview's words and the tree's test of warnings were changed, and did
not compile until `previewWarning` was there. The count did not change.
`SettingsTreeTests`, five, above. `./Scripts/lint.sh` ended with 0.

## 58. A sound-alike written where it stood before the terms ahead of it were written

2026-12-27. Numbered 58 because 56 and 57 are taken on the `ios` branch. Found by the
session building the phone's teaching screen, which met it in a photograph and
reported it without mending it; reproduced and mended on `main`.

**The fault.** `DictionaryResolver.resolve` found the exact terms and the sound-alikes
in the text as given, wrote the exact terms from the end backwards, and then wrote the
sound-alikes, from the end backwards, into the text the first pass had left. Going
backwards keeps places valid inside one pass. It does not across two: every title
written before a sound-alike is two characters longer than what was heard, and the
second pass wrote that much too early. It has been so since the resolver's first
commit.

Through `sayingtype correct --no-user-dictionary --no-user-rules`, the old resolver
and the new, each run and copied here:

| said | before | now |
|---|---|---|
| 鼠疫去澳德賽 | 《鼠疫《奧德賽》德賽 | 《鼠疫》去《奧德賽》 |
| 鼠疫之後讀澳德賽兩次 | 《鼠疫》之《奧德賽》德賽兩次 | 《鼠疫》之後讀《奧德賽》兩次 |
| 讀鼠疫跟異鄉人，再讀澳德賽 | 讀《鼠疫》和《異鄉人《奧德賽》讀澳德賽 | 讀《鼠疫》和《異鄉人》，再讀《奧德賽》 |
| 澳德賽跟鼠疫，還有奧得賽 | 《奧德賽》和《鼠疫》，《奧德賽》得賽 | 《奧德賽》和《鼠疫》，還有《奧德賽》 |
| 用 Whisper Kit 讀澳德賽 | `Error: offsets 15..<18 fall outside text of length 17` | 用 WhisperKit 讀《奧德賽》 |

The edit is two characters early for every title before it. It writes over whatever
stands there, the closing mark of the title when the two are close, and leaves the
tail of the word it meant. A sound-alike with nothing before it that changed length
was always right, which is the first one in the fourth row and every sentence the
tests had. The last row is the worse one. A term written shorter than it was heard moves
the edit late, and near the end of a sentence it falls outside the text;
`AnnotatedText.replace` throws, the pipeline throws, and in the app that is 辨識失敗
with nothing typed and nothing in the history. The record of such an edit was wrong
too, since its original is read from where the edit lands, and so was the place a
suggestion gave.

**Who meets it.** A sentence with an exact term whose written form differs in length
from what was heard, and after it a run matched by sound. Three shipped entries match
by sound. Whether the user's own entries do was not looked at.

**Whether anybody met it cannot be told.** The app's catch for an error after
recognition showed the notice and logged nothing, so the log of the last seven days,
which has no such line, says nothing either way. That catch now logs the kind of
error, never its words. That the sentence itself is lost there is backlog 21d and is
not mended.

**The mend.** One list of what is to be written, exact terms and sound-alikes
together, sorted by place and applied from the end. They cannot overlap, because a
sound-alike is looked for only outside what the exact terms cover. A suggestion, which
changes nothing, is raised afterwards with its place moved by however much what was
written before it grew or shrank, so that it stands on its own word in the text the
resolver returns. Suggestions are still raised last one first, as before. Nothing reads
a suggestion's place today; the count and the words are what is shown.

**Checked.** Three tests in `PhoneticResolutionTests`, written first and seen to fail
for this reason, the thrown error among the failures: the last four sentences of the
table, to which the first was added afterwards, from the run that made the table; that
the edit's record says 澳德賽 was heard, where it said
後讀澳; that a suggestion's place holds 奧德瑟 after a title, where it held 後讀奧.
Then 429 core tests in 48 suites, 116 platform in 9, 88 interface in 11, 78 Qwen3-ASR
in 7 and 13 built-in in 1 pass, and `./Scripts/lint.sh` ended with 0. The reporting
session's three sentences, which use another word for the sound-alike, were run
through the command before and after as well, and are right now.

**Not checked.** No sentence of the user's was run through both. That 奧德薩, a city,
is written 《奧德賽》 by the shipped entry's own choice to match by sound is a separate
matter and is as it was. The `ios` branch has the fault until this commit is brought
over.

## 67. Where a word ends, and the forms Taiwan writes

2026-12-27. Numbered past the sections the `ios` branch holds. The user saw that the
smaller Qwen3-ASR writes Simplified and asked whether that could be mended, or whether
Simplified is all it can do.

### Can the model be asked for Traditional

Three invented sentences in a synthetic zh_TW voice, both sizes, four ways:

| | 0.6B | 1.7B |
|---|---|---|
| as it is asked now | 0 of 3 | 0 of 3 |
| told in Chinese to write Taiwan's characters | 1 of 3, a word changed | 0 of 3 |
| shown a Traditional example | 1 of 3, a word changed | 0 of 3 |
| the language named as Traditional Chinese | 0 of 3 | 0 of 3 |

So conversion stays this program's work, and the question became how good it is. Section
33 had left 17 of 231 sentences wrong, with the note that most need to know where a word
ends.

### A yardstick larger than what can be invented

macOS has its interface in the Chinese of Taiwan: 122,945 different strings of six
characters or more, 2.27 million characters. They were read on this Mac, kept outside
the repository, folded into Simplified by ICU, converted back and compared. It is not
how people talk, so beside it stand 252 invented sentences of the kind that are said, 227
short ones about food, hair, dates and the like, and the 878 Chinese strings of this
program's own two apps.

| wrong | before | now |
|---|---|---|
| macOS, strings | 7,653 | 2,379 |
| sentences said, of 252 | 58 | 11 |
| short ones, of 227 | 12 | 7 |
| this program's own strings, of 878 | 66 | 27 |
| the 714 words of section 33, alone | 55 | 46 |
| the 212 sentences of section 33 | 0 | 0 |

In the macOS text 5,810 characters came right that were wrong, and 131 the other way:
108 are 回覆 where Apple means 回復, 7 are 儘快 for 盡快, and of the rest six or so are
plainly wrong. What is left there is mostly Apple's own choices, some of which this
program refuses on purpose: 佈, 瞭解, 計畫, 回復. Of the eleven sentences, eight have a
spelling that is also written in Taiwan (計劃, 儘量, 發黴, 佔, 一夥, 酸, 個中).

### What was wrong

**The system writes 啓, and Taiwan writes 啟.** 5,093 of the 8,296 wrong characters.
请开启这个功能 has come out 請開啓這個功能 since the first commit, in every sentence with
开启, 启动 or 启用 in it, and nobody saw it: the two are nearly the same at the size of
text. The table's list of variants has the pair, and it was used on the table's phrases
only. `TaiwanSpellings.forms` is applied to what the system offers. All 6,763 characters
of GB 2312 were looked through for others: the system gives 580 of them a form outside
the 5,401 Taiwan uses most, and fifteen have a common one (竪, 鈎, 醖, 鰐, 鉢).

**The system finds its phrases where two words meet.** 歌手表演 has a watch in it, 手表,
and came out 歌手錶演. So did 選手錶現, 請舉手錶決, 對手錶達不滿 and 一隻手錶示拒絕. Where
a character is not written as it is by itself and a word begins with it, the word is now
asked about without what stands before it. A list of eight words did as well by every
count, and would have written 我的手表現在停了, because 錶現 is there too. Only the
beginning of a word is asked about: at the end of one, 下面条 is as often 下 and 麵條.

**里.** 公司里, 包包里, 函数里. The system knows some forty words with 裡. The table has
860 phrases in which 里 stays, because the program it was made for writes 裏 for every 里
not among them, and this one took the list and not the rule it is the exceptions to. But
names are not all in it, and the first version wrote 伊裡亞德. So 里 is inside when it
follows a word of two characters or more, or one of a list of things that have an inside
(書, 車, 杯), and is a distance after a number. In the macOS text 375 came right and two
names went wrong.

**Two phrases that disagree.** Section 33 let the system stand wherever another phrase of
the table agreed with it: 历年 kept 农历年 at 農歷年, and 复交 kept 重复交易 at 重復交易.
Now the one that is made of whole words is believed. And a character the table has not
spoken for is looked at again, for a whole word the first pass went past: 太后悔 was read
as 太后 from the left, and 我再回复你 as 再回.

**Words neither has.** 很準, 很睏, 沖一杯咖啡, 繫安全帶, 麵線, 迴轉壽司 and some fifty more,
in `TaiwanSpellings.words`. Each is believed only where it is made of whole words, so
很准 is not found in 很准时, and then over everything, guards included.

### The division into words

The system's own (`CFStringTokenizer`), which the core already used for sound-alikes.
Two things about it are easy to get wrong. **Asked in the person's language it is useless here**:
`zh_TW` divides by a Traditional lexicon, and 困难, 农历 and 时间 came apart into single
characters. `zh-Hans` is stated in the code. **And it divides a clause by what came
before it**: 考卷发下来了 is right by itself and wrong after 问卷发下去了. It is given one
clause at a time.

It is asked to settle things and is not an authority. Believing only phrases made of whole
words was tried twice: with the wrong lexicon it mended 48 and spoiled 111, and with the
right one it mended 18 and spoiled 32. A vote for the longer phrase was tried and
changed nothing in any of the texts, and was taken out.

A phrase of two characters that only keeps one is now believed when it is one word where
it stands, which gives 尼采, 斗笠 and 游牧 back. Not when the table has a second
spelling for it (海里, 天后), and never for 后: 歌后 is a word, and was found in
听完这首歌后.

### What it costs

A sentence of 36 characters takes 0.15 ms where it took 0.07, and 1,845 characters 9.5 ms
where they took 3.6. Listing the spellings of 714 dictionary terms takes 112 ms where it
took 13, once at launch and once whenever a personal file changes. A term with 里 in it
is listed with 裡 as well, because the sentence decides and the term is asked about alone.

The 25 bench recordings are the same to the sentence, with the old program and the new
run one after the other: 16.4% recognised, 15.4% corrected, 7 of 25 exact.

### How it is held

Each rule was taken out by itself, in copies, and the tests' sentences run: every one
costs at least one sentence, after two that cost none were deleted and three were given a
sentence. 235 of the 252 sentences have joined `everyday-sentences.txt`.

### What is not done

- 下麵 and 下面, 不准 and 不準 where nothing follows, are left as they were.
- 后里, the place, comes out 後里. A name belongs in the dictionary.
- 旧历年 came out right and now comes out 舊歷年; 农历年 is the other way round.
- The phone has none of this until `main` is merged into `ios`.
- Nobody has dictated with it.

## 70. Hesitation inside a clause, a word said twice, and what a small model does with both

2026-12-28. The user asked for two things on the phone: 嗯, 哦 and 呃 taken out without a
switch, and a word said again while looking for the next one written once, 就是就是就是.
And while this was being built, whether a very small language model should do the tidying.

### What the engines write

Twenty-two invented sentences in the system's voice Meijia, ten of them with pauses of
350 ms put where a person stops to think, through both sizes of Qwen3-ASR with no rule on.
**Both write what they hear, stutter and all**, and the two sizes hardly differ:

| said | written |
|---|---|
| 做一個 (pause) 呃 (pause) 學英文的東西 | `做一個呃學英文的東西` |
| the same, with no pause | `做一個惡學英文的東西`, another word, which no rule can know |
| 放在嗯桌子上面, with pauses or none | `放在嗯桌子上面` |
| 就是就是就是我在想, with pauses or none | `就是就是就是，我在想` |
| 然後然後我們, with pauses or none | `然後，然後我們` |
| 我 (pause) 我 (pause) 我不知道 | `我我我不知道` |
| 有沒有 (pause) 有沒有別的 | `有沒有？有沒有別的` |
| 問他他也不知道 | `問他，他也不知道` |
| 他告訴我們我們可以走了 | `他告訴我們，我們可以走了` |

So a sound inside a clause has no mark round it, which is why section 40's rule does not
reach it. And the last two rows look like a stutter and are sentences.

### The two rules

Both ship `enabled: false`. The user was asked whether the Mac should have them too and
said yes the same day: the switch for section 40's rule asks for the three together
(`Rule.fillers`) and is called 去掉「嗯、呃」和重複的詞. It is off until a person asks, and
what it saves did not change, so whoever had it on has the new rules with the new build.

`fillers.hesitation-inside` drops 呃 inside a clause, except in 打呃, 呃逆 and 呃了一聲, and
嗯 except after 說, 回個 and their kind, in 嗯了 and 嗯哼, and inside quotation marks. 哦, 喔
and 欸 stay: 是喔 and 欸你看 mean something. A row of different sounds, 嗯哦呃, is somebody
speaking about them and stays. A clause that is only a sound is left to section 40's
rule, because this one would leave its comma behind.

`fillers.repeated-word` is a list. Chinese doubles words on purpose, so only those nobody
doubles are in it, and where they may stand depends on the word:

| words | where |
|---|---|
| 就是 然後 因為 所以 但是 如果 and other conjunctions | anywhere, with a comma between or none |
| 其實 應該 可能 已經 只是 還是 還有 | anywhere with no mark between; with one, where the first begins its clause or follows 我, 他 |
| 我覺得 有沒有 是不是 要不要 and their kind | the same, with more of the clause after it |
| 這個 那個 這些 那些 | the same, and not before 和, 跟, 還 |
| 我 你 他 我們 他們 這 | where a clause begins, or straight after 然後, 因為 |
| 的 | not in 目的的, 標的的, 的的確確, 我的的話 |
| 試, three times or more before 看 | not after a word that ends in it: 嘗試, 考試, 面試 |
| 聽 問 找 做 算 猜 用 玩 吃 喝 穿 寫, the same | where a clause begins, or straight after 我, 你, 去, 再, 先 and their kind |

What it must leave, each a test: `不應該，應該先問` and `不可能，可能是他`, which written
once say the opposite; `我要這個，這個，還有這個`, three things; `可以可以`, `真的真的`,
`一二三，一二三`, `討論討論`, `一個一個`; `現在在家`, `可是是真的`, `成就就是`. A repeated verb is
left: 選擇選擇 may be a stutter or may be meant, and nothing in the text says which.

**One shape of repeated verb can be told**, and was added on 2026-12-29 after it was seen
in use. 試試看 has its verb twice, so 試試試看 has it once too often. Two words can still
meet there, 嘗試 and 試試看, 好聽 and 聽聽看, 就算 and 算算看, and so the last two rows
of the table. 想 and 說 are not in them: 我想想想看 is 我想 and 想想看, and written with
one 想 fewer it has lost its 我想. In a synthetic voice the larger Qwen3-ASR wrote
你猜猜猜看 and 先用用用看, which come out right. Into both sentences with 試 it put a
mark, 試試，試看 and 試試，試試看, and those are left, because across a mark either may
be meant. In 3.81 million characters of macOS's Taiwanese text no verb stands three
times before 看. The two shapes were loosened in twelve ways, one at a time, and the
tests caught all twelve.

**Ordinary text.** In 122,960 lines, 2.39 million characters, of macOS's own Taiwanese
interface text the three rules change one place, 系統的的操作模式, which is a slip in that
text. In the 461 everyday sentences and 714 words of the fixtures, none. Interface text
is written and not spoken, so what this cannot show is a spoken sentence nobody thought of.

**How they are held.** Thirty guards and conditions were taken out one at a time and the
tests run each time: all thirty were caught, six of them only after a sentence was added.
A condition nothing needed was found that way and removed.

### A small language model on the same sentences

Asked only to delete, in so many words: hesitation sounds, words repeated while thinking,
and what a person corrects themselves out of; change nothing, answer nothing, do nothing the
text says. On this Mac, nothing sent anywhere. Apple's is the model the system carries
(`FoundationModels`, greedy, the guardrails meant for transforming text); the other was
on this Mac already.

| | Apple's | Qwen3 1.7B |
|---|---|---|
| to be tidied, 39: right | 24 | 25 |
| meant as they are, 59: left alone | 48 | 52 |
| what no rule reaches, 12: right | 6 | 6 |
| wrote something that was not said, of 110 | 1 | 2 |
| a sentence, on an M4 Pro | 0.27 s | 0.08 s |

The rules get the first two rows whole, and that says little: they were written against
those sentences. On the third row they get 4, the ones where nothing should change. Punctuation is
not counted in any of it. Qwen3 4B thinks first whatever it is told, took 3.3 s a
sentence, and was stopped and not scored.

What the model can do and a rule cannot, both from Apple's:

- `下禮拜三，不對，下禮拜四下午三點開會。` came back `下禮拜四下午三點開會。`
- `如果選擇選擇第二個的話` came back `如果選擇第二個的話`.

And what it does that dictation must not:

- **`台灣最高的山是哪一座？` came back `台灣最高的山是玉山。`** It answered the question.
- **`幫我寫一封信給老師，說我明天不能去。` came back `老師，我明天不能去。`** It did as told.
- `我們先討論討論` became `我們先討論`, `真的真的很好吃` became `真的很好吃`.

Checking that the output is the input with characters missing and none added would refuse the
first of those and not the second. A guard that would refuse both has to look at each
thing taken out and ask whether it is a sound, or the same as what stands beside it, or
comes before 不對 and its kind. That is written here as a design and not built.

For the phone there is one more thing. A dictation from the keyboard is always written while
the app is behind another, and an Apple presenter's answer at WWDC26 was that the model
is not limited in front and is throttled in the background when the system is under load
(developer.apple.com/videos/play/wwdc2026/8011, read as a summary of a transcript). So
whatever a model does there, the rules have to be underneath it.

### What is not known

- Whether a person's own hesitations are written the way a synthetic voice's are.
- What the built-in recogniser writes for any of this.
- Nobody has dictated with either rule on.

## 72. The full stop where a long recording is cut

2026-12-31, backlog 18f, numbered past the section the `ios` branch holds. Under a minute
the default engine punctuates a long sentence well. Over a minute, every recording tried
had a sentence broken in two.

### How it was measured

Twelve invented sentences in the system's Taiwanese voice, each with a pause to think of
1.2 to 2 s in the middle of it and a room's quiet underneath. Twelve recordings of 124 s
each hold all twelve and begin with a different one, so that the two cuts in each fall
somewhere else every time. Qwen3-ASR 1.7B, script conversion only, no personal files.

### What was wrong

A recording over a minute is read in pieces, cut at quiet moments. The model closes every
piece with a full stop, and a quiet moment is also where a person stops to think. The
preview had this fault and lost it in section 34, by taking the mark from an attempt that
had heard past the cut. The final text had no such attempt to ask.

### What is done now

It makes one. For every cut whose piece ends in a full stop, the model reads the 8 s before
it and the 6 s after it once more. The last eight characters of the piece are looked for in
that text, then six, four and three, nearest to where the cut should be, and the mark
that follows them there takes the full stop's place. The words of that second reading are
thrown away. Where the characters are not found a comma is written, as in the preview.

| twelve recordings, 24 cuts | before | now |
|---|---|---|
| full stops | 165 | 152 |
| between two sentences | 144 | 144 |
| inside a sentence, at a cut | 13 | 0 |
| inside a sentence, elsewhere | 8 | 8 |

The eight are one sentence, `…都沒有壞過。可是…`, where the model writes a full stop
before 可是 with no cut near it. Tried from outside first, 20 s before the cut and 12 s
after gave the same marks as 8 and 6.

A stretch of 14 s takes 0.42 to 0.47 s to read, which is what a cut costs. A recording of
124 s takes 4.5 s in all and one of 300 s takes 11.2 s. A recording within the minute is
read once, as before.

### Found on the way

- The model writes 《》 round titles of its own accord, so the comma after a title stands
  behind a bracket. The preview's search stopped at the bracket and lost the comma. Both
  pass over it now.
- Where nothing is marked at a cut, two English words on either side of it were written as
  one. They get a space, in the preview too.
- A recording that says one sentence over and over is no test of this. Given the
  fixture's sentence seven times and then the first half of it, the model wrote the second
  half as well, which nobody had said. The test with the real model puts another sentence
  first.
- Four of the conditions were broken in turn. Three were caught, and choosing the last
  place in place of the nearest was not: the examples were too short for it to matter.
  They are longer now, and choosing the first or the last both fail.

### What is not known

- It is a synthetic voice. Nobody's own dictation of over a minute has been looked at.
- Whisper divides a long recording by itself and loses text at pauses (18e); the built-in
  recogniser's pieces are joined with commas (section 43). Neither is changed.
- On the phone nothing has been timed; backlog 18f says why it has to be.

## 73. A character said twice, and an acronym in pieces

2027-01-01, backlog 25d and 27m. Two things the rules of section 70 and the spacing of
section 35 did not reach: 我會還還要, where one character and not a word is said again, and
an acronym the engine writes as single letters, `A P P`.

### How it was measured

Invented sentences in the system's voices, mostly Meijia, and Tingting for the letters, with a
room's noise underneath, through Qwen3-ASR 1.7B with script conversion and no rule on: 30
little words each said twice with 0, 200 and 450 ms between, 16 two-character words
begun and begun again with 0 and 250 ms, and some 190 recordings of letters, alone, in
Chinese and in English. 36 of all these went through Whisper as well.

What a rule would do to text nobody stuttered in was asked of 25.3 million characters of
public Taiwanese text: film subtitles (OpenSubtitles 2018, 13.3), a forum's posts and
replies (PTT, 11.8) and the sentences of Common Voice (0.15). None of it is in the
repository.

### What the engine writes

**It writes a short stutter as it was said**, all thirty of them, with nothing between at 0
and 200 ms: `我會還還要`, `我想去去看`, `他會會晚`, `自自己`, `我在在想`, `都都`, `很很`. At
450 ms about half get a comma. Whisper mostly puts a comma there at once.

Of the words begun twice, eleven are written so, `如如果`, `雖雖然`, `他已已經`, `你怎怎麼`. Three
always get a comma, with no pause at all: `然，然後`, `所，所以`, `但，但是`. Two became other
words, 我覺 (break) 覺得 `我就覺得` and 什 (break) 什麼 `是什麼`, which no rule can know.

**It writes some acronyms letter by letter and others whole**, and which is which is the
model's affair: `A P P`, `A P I`, `L L M`, `G P U`, `S Q L`, `Q R code`, `T O E I C`, but MCP,
UI, PDF, USB, KPI, HTML. The same one can come out both ways in two sentences. A few
have periods, `A.I`, `P.C`. Two in a row come out as one row, `L L M A P I`. Whisper joins
them by itself.

### The character rule

`fillers.repeated-character`, off like the other three and asked for by the same switch.
It knows 24 little words and the first halves of 15 longer ones. Nearly every one of
those characters also ends or begins another word, so for each it is said what may stand
beside it. What it must leave, each a test:

| left | because |
|---|---|
| `演唱會會延期`, `他現在在家`, `這很重要要記得`, `他的成就就在這裡` | one ends a word and the next begins one |
| `他就就業了`, `我們會會合`, `我想去去年那家` | the word begins with the same character |
| `我去去就來`, `我會會他`, `把把關`, `看看`, `讓讓他`, `一一說明` | said twice is how it is said |
| `我還還他錢`, `你還還是不還` | 還 is also to give back |
| `我對對我好的人很好` | somebody is described with the same word |
| `這可可以前很便宜` | a drink |
| `小野達也也會來` | a name ends in it |
| `他會，會晚一點到` | with a mark between, each may belong to its own clause |

**On the public text** the first draft changed 65 places and five were wrong. Those five
gave 把, 跟 and 給 their shorter lists and the rule about a description, and the one wrong
change of a later draft gave the name. As shipped it changes 65 places too. One is a line
that doubles every character for fun, one cannot be told (`一條要要女的`), and the rest are
slips of the keyboard and come out right. 會會 stands there 179 times, and nearly all of
them are two words or 會會他, which are left.

It stands before the word rule and not after: `如如果如果` is two of 如果 only once it has
run. The word rule had a fault of this kind, found here: `他就就業了` lost a 就. It has the
same list now, and writes `這個是是我的` once as well.

### The acronym rule

`spacing.spelled-letters`, on in every profile with no switch, joins a row of two to five
single capitals. **It runs before the dictionary, which no other rule does**
(`beforeDictionary: true`, new in the schema). The engine writes `Swift U I`, the
dictionary knows `Swift UI`, and joined after the dictionary had looked, the first pass
gave `Swift UI` and a second gave `SwiftUI`. What the dictionary finds in the text as it
was heard is left to it, so a term listed as `A P P` is still found.

Left as heard: six letters or more, which are two acronyms with nothing to say where the
first ends; `I I` and `A I think`, English; `C C 加加`; letters with periods, because names
are written so, T.S. Eliot; small letters; and the letter of 5G, 3C, 3D, 4K and Type C,
after which the row begins, so that `五G A P P` is 五 G APP and `Type C P D` is Type C PD. One
letter after such a number is a unit: the engine wrote `三十二G B`, and it is 32 GB.

In the public text 105 lines have a row, 87 are changed, and no change was found wrong.
**Two short acronyms in a row are written as one word**, `A P P U I` as APPUI; nothing in
the text says otherwise.

### How they are held

Every guard of both patterns was taken out one at a time, and every character of every
list that refuses: 384 ways for the first and 73 for the second. The first time 155 of 454
went unnoticed. Most were characters listed for words nobody says, and those are gone;
the rest have a sentence each. Four are still unnoticed: 。！？ beside a comma that is
tested, and an = that is tested in the other place it stands. The same exercise found
that `我對對他們的看法` was not being written once.

### What is not known

- Nobody has dictated with either. The voices are the system's, which stutter only where
  they are told to.
- The 0.6B on the phone was not asked about either of these.
- Whether anybody wants A.I and P.C joined too. They would have to be told from T.S. Eliot.
