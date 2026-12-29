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
  typed, for a dictation longer than any yet made. Backlog 18f.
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
Those stretches are also joined with full stops (backlog 18f), which a recording of five
minutes has at least four of.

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

## 51. The phone: a first build, and what a simulator can say

2026-12-25, at the user's word, on the `ios` branch. They asked for an iPhone app on
2026-12-18 as a later goal, and on 2026-12-24 said what shape: one app that is the place
of control, and a keyboard that comes with it and is switched on in the system's keyboard
settings, in this repository in a folder of its own. They pointed at a product of that
shape; nothing of it was looked at, and what was taken is the shape as they said it.
Their answers before that: Full Access is wanted, a free developer account first, a
button that listens as the Mac's key does, and no logo yet.

**Nothing in this section ran on a phone.** The phone was not here. What follows is what
compiling and a simulator can say, and the questions they cannot answer are listed as
questions. The one part written later is "Signed and installed", at the end: the build
is on a phone since 17:52 on 2026-12-25. The user opened it later that day, and what
they said of it is under "On the phone, by the user's account".

### What was built

- `iOS/`, an Xcode project with two targets and no code of its own: the app, and a
  keyboard extension inside it. It is the one `.xcodeproj` in the repository, because an
  app with an extension cannot be made by SwiftPM alone. Its sources are two folders read
  from disk as they are, so adding a file changes no project file.
- The app: one button, tapped to begin and tapped to end, the built-in recogniser
  (`AppleSpeechEngine`, unchanged, with `zh-TW`), and `Pipeline` in Correct mode with the
  writing profile and the shipped dictionary and rules, copied into the app as folders.
  The sentence is shown with what the engine wrote under it when the two differ, and has
  two buttons: 複製 and 交給鍵盤.
- The keyboard: 貼上剛才那句, which types the sentence the app left; 試鍵盤錄音, the
  experiment below; and a space, a delete and a return. It has no letters.
- In the package, so that a Mac tests them: `PhoneDictation`, what a tap and the
  microphone's answers do; `MicrophoneOpenings`, which opening of the microphone is the
  live one; `HandoffStore`, the sentence left for the keyboard.
- The package's manifest names iOS 17 beside macOS 14. `SayingTypeCore` and
  `AppleSpeechEngine` compiled for iOS with no change to either.

**One change on the Mac's side.** `AudioResampler` moved from `SayingTypePlatform`, which
imports AppKit and cannot be built for a phone, to a target of its own, `SayingTypeAudio`,
with nothing in it changed. `DeviceRun` and `MicrophoneRun` import it. The Mac's tests
pass as they did.

### What was checked

| | |
|---|---|
| Simulator, debug | builds |
| Device (arm64), debug and release, signed by nobody | builds |
| The app, release, for a device | 4.4 MB, of which the keyboard is 340 KB |
| What the keyboard links | Foundation, AVFAudio, SwiftUI, UIKit |
| Networking symbols in either binary (`URLSession`, `CFNetwork`, `nw_`) | none |
| Tests | 723 in 77 suites, from 685 in 73 |

**The pipeline on the phone writes what the Mac's writes.** Given 我昨天读奥德赛跟鼠疫，
重复看了两次。 as if the engine had written it, the simulator's screen showed 我昨天讀
《奧德賽》和《鼠疫》，重複看了兩次。 That is conversion, both titles from the dictionary,
the conjunction rule between two books, and 重複 where ICU alone writes 重復, so the
phrase table was found in the app's bundle.

**The app and the keyboard found the same folder, in the simulator.** The app left that
sentence; the keyboard, a separate process, came up saying 有一句等著. Nothing is signed
in a simulator, so this says the two programs agree on where to look and nothing about a
free account.

Photographs taken and looked at, in light and dark: the main screen with a sentence, the
page about the keyboard, and the keyboard itself over the field to try it in. A simulator
booted from the command line has no window, and nothing was pressed in anybody's
session. `iOS/README.md` has the commands.

The log, read back from the simulator, had four lines, each `a sentence was left for the
keyboard`, and no word of the sentence.

### Faults found before any phone

Reading the code again before asking a person to install it found three.

1. **A recording given up before the microphone answered left it listening.** The first
   time, the system asks whether the app may listen and the person answers when they
   like. A second tap meanwhile closed a microphone that was not open yet, and the
   opening arrived afterwards with nobody asking for it. The first mend, closing whatever
   was open when a late answer came, was wrong the other way: it closed the recording
   begun after it, and the screen would have said it was listening to nothing. Every
   opening has a number now, and one given up is never opened and closes nothing later
   than itself (`MicrophoneOpenings`, nine tests for the orders they can arrive in).
2. **A phone locks itself after half a minute untouched**, and a person speaking does not
   touch the glass. The app leaving the screen ends the recording, so a dictation would
   have ended at thirty seconds. The lock is held off while listening and only then.
3. **Headphones put on or taken off stop the audio engine**, and the clock would have
   gone on counting over a microphone nobody was reading. The recording ends there now
   with what was heard, where the Mac goes on with the new device.

None of the three was seen to happen. They were found by reading, and only the first has
tests.

### What the review found

The other session read the build the same day and found four things. None was seen to
happen either.

1. **A sentence could be lost by leaving the screen.** Leaving ends the recording and
   gives what was heard to the engine, as it should. But a phone stops an app that is
   not on its screen, the engine with it, and the engine's error was called 辨識失敗
   with the sound already dropped: a sentence thrown away with nothing wrong with it.
   Two things are done now. The app asks the system for time to finish the sentence in
   hand, which is about half a minute and may be less. And a failure that follows an
   absence is not believed the first time (`Absence`, seven tests): the sound is still
   in memory, and it is given to the engine again at once if the app is back, or kept
   until it is. A second failure is a failure. **What is not mended: an app the system
   ends while it is away loses the sentence**, because the sound is only in memory, and
   writing what was said to disk is something a person asks for. Whether the built-in
   recogniser works at all off the screen is not known.
2. **"Typed once" depended on the keyboard being able to remove the file.** A keyboard
   that could read the shared folder and not write to it would have typed the same
   sentence at every press for ten minutes. `take` removes first and hands over only
   what it removed; a sentence that will not go is `stuck`, is not typed, and the
   keyboard says why.
3. **The file is asked to be one the system keeps locked while the phone is**
   (`completeFileProtection`). A keyboard is only on the screen of an unlocked phone, and
   the app writes it on the screen, so this should cost nothing. It brought one change
   with it: a file that cannot be opened is no longer taken for rubbish and is left,
   until by its own date it has waited ten minutes, and then it goes unread like any
   other. **The simulator keeps no file locked, so none of this was seen to work**: the
   tests make a file unreadable by its permissions, which is the same refusal from a
   different cause.
4. **複製 puts the sentence on the system's pasteboard, and with Universal Clipboard on
   the system carries that to the person's other devices, through Apple.** It is the
   person's own act, and speaking on the phone to paste on the Mac may be exactly what
   is wanted, so nothing was changed. But "nothing leaves the phone" is not true of what
   is copied, and the README says so now. Whether the copy should stay on the phone
   (`UIPasteboard`'s `localOnly` does that) is a question for the user; backlog P10.

### Two things the simulator showed that nobody had asked

- **The system's question about speech recognition says the sound is sent to Apple.** Its
  words are the system's: 此 App 的語音資料會傳送給 Apple 來處理你的要求. Ours come under
  them and say the opposite, that it happens on the phone only, which is true of what the
  engine asks for: it refuses to recognise when the device cannot do it by itself. A
  person reading the first paragraph has no reason to believe the second. Whether to say
  so before the question is put is not decided.
- **The system draws its own dictation microphone under a custom keyboard**, at the
  bottom right, in this simulator. That is Apple's dictation and not ours; whether a
  phone shows it too was not seen.

### What only a phone answers

1. Whether `zh-TW` is recognised on the device. If not, the app says the phone can only
   do it by sending the sound away, and stops there.
2. Whether a keyboard may listen. `MicrophoneProbe` asks permission, sets the session's
   category, activates it, finds an input, starts an engine and listens for two seconds,
   and reports the last step reached, the system's error code, the number of samples and
   the loudest. It keeps no sound. **A microphone that opens and hears only zeros has not
   been given to us either**, so only a peak over 0.001 is called hearing.
3. Whether the shared folder exists when signed with a free account. The signing gives
   it, as "Signed and installed" says; whether the app and the keyboard then see the same
   folder on the phone is still the question.

### What is not known

- Everything that needs a thumb: the button, the system's two questions, the level, the
  clock, the limit at two minutes, a telephone call in the middle.
- How long the microphone takes to answer. The log has `listening N ms after the tap`.
- Whether the touch that says "now" reaches the hand; it is asked for after the
  microphone is listening, and the session is told to allow it.
- How the built-in recogniser does on this voice through a phone's microphone. On the Mac
  it is the least accurate of the three, 21.5% of characters wrong; section 43.
- How much memory the keyboard takes. It holds no dictionary, no rules and no engine.
- Whether a sentence in hand survives the app leaving the screen: whether the time asked
  for is given, whether the recogniser works off the screen, and whether the second
  attempt on return succeeds. Locking the phone mid-sentence is the way to see.
- Whether the file left for the keyboard can be read by it under the protection asked
  for, in every state a keyboard is shown in.

### Signed and installed

2026-12-25, between 17:39 and 17:55. The user chose a bundle identifier and agreed that
Xcode make a development certificate in their keychain and register the phone and the
identifier with their free account, done by command. The identifier and the team are in
`iOS/Config/Local.xcconfig`, which git ignores, and nowhere else.

- **Xcode knew the account and not its team.** With the account signed in, its
  preferences had no team, the keychain no identity, and there was no profile. The user
  was asked to click the account once under Settings, Accounts, and, if no certificate
  came of that, to add one there under Manage Certificates. They said the step was done
  and not which of the two it took. Afterwards the preferences had one team, a personal
  one, and the keychain a development certificate made at 17:39. **Which of the two made
  the certificate is not known.** Nothing here could have done either for them.
- **A free account signs from the command line.** `xcodebuild` for the phone, Release,
  with `-allowProvisioningUpdates -allowProvisioningDeviceRegistration`, registered the
  phone and both identifiers, fetched two profiles and signed. Its log runs from
  17:51:57 to 17:52:22, twenty-five seconds, and it only linked and signed: the unsigned
  Release build before it had compiled everything. Whether the keychain asked the user
  for anything in that time was not seen. It was not known that this works without
  Xcode's window.
- `codesign --verify --strict` passes on the app and on the keyboard inside it. **Both
  are signed with the group, and both profiles grant it.** The profiles are for the one
  phone and end on 2027-01-01, seven days on.
- `devicectl device install app` put it on the phone, where it is listed as 0.1 (1).
  Asked to open it from the Mac, the phone refused: `FBSOpenApplicationErrorDomain`
  error 3, the profile not yet trusted by the person. That is the step under 設定 →
  一般 → VPN 與裝置管理, and theirs.
- **The new identity was not counted valid before the build and is after it, and what
  changed that was not seen.** The certificate is issued by Apple's G3 intermediate. At
  17:51:16, forty seconds before the build, the two keychains searched held one
  intermediate of Apple's between them, the one that ended in 2023, in the system's
  keychain, and `security find-identity -v` listed only the Mac's own self-signed
  identity, though `security verify-cert -p codeSign` passed on the new certificate. At
  17:55 the login keychain holds the G3 intermediate and the G6 one, and both identities
  are listed valid. Nothing here added a certificate. Whether `xcodebuild` or Xcode put
  them there, and whether before the signing or after it, was not observed: the Mac's
  log for those minutes names neither. So it is not known that an identity the keychain
  calls not valid can sign. If a build on another machine stops at CodeSign over trust,
  the intermediate is the first thing to look for.
- **The phone's log cannot be collected without root**: `log collect --device-udid`
  answers `Must be root to collect logs from attached device`. The subsystem is the
  fixed `dev.sayingtype.SayingType` whatever the bundle identifier is, so the predicate
  the Mac uses still finds the lines once something can read them. Backlog P12.

### On the phone, by the user's account

2026-12-25, after the install. The user trusted the developer on the phone, opened the
app and tried it, and said what happened in the other session, by dictation and through
a dialog there. Nothing was read from the phone: its log cannot be collected from the
Mac without root. So this is their word, for one try.

1. **`zh-TW` is recognised on the device.** Asked whether the sentence they said in the
   app came out as Chinese, they answered 有，大致正確. One sentence. Which characters
   were wrong was not said.
2. **A keyboard may not listen.** 試鍵盤錄音 answered with the line that begins
   系統不讓鍵盤錄音. That line is shown only when the microphone's permission was not
   what stopped it, so the probe was refused at a later step. The step and the
   system's error code were not read out then; a later build's record has them, the
   start of the audio engine and 2003329396, in section 52. Apple's guide for
   extensions says the same in general: a custom keyboard has no access to the
   microphone.
3. **The shared folder: not answered.** They did not say whether 貼上剛才那句 typed
   the sentence. What they said is that it is not needed: the recording is made in the
   app, and they would copy it there. (Their word was dictated and is read by its
   sound.)

With no recording and no pasting, the keyboard has nothing they want on it as it is.
Asked what should become of it, they chose to have the kind of keyboard with a
microphone key looked into before anything is built, and the keyboard and 交給鍵盤
stay as they are until they have chosen a shape. Backlog P3.

Not known still: everything under "What is not known" above, and whether the sentence
left for the keyboard reaches it on a phone.

### Tests

723 in 77 suites, from 685 in 73. `PhoneDictationTests`, ten: a whole recording from tap
to tap, an engine that is not ready, a second tap before the microphone answers, the
answer to an opening that was given up, a microphone that will not open, an answer that
comes twice, the limit, an interruption while listening and while opening, a tap while
the last sentence is being recognised, and an engine's answer when nothing was.
`HandoffStoreTests`, ten: what is left is what is taken, to the last digit of its date;
taken once; looking leaves it there; a second sentence takes the place of the first; one
that waited too long; one dated in the future; nothing left for empty text; a missing
folder and a file that is no sentence; the permissions; and a program built without the
group. Two more after the review: a sentence that cannot be removed is not handed over
however often it is asked for, and a file that cannot be opened is left until it has
waited too long. `MicrophoneOpeningsTests`, nine. `AbsenceTests`, seven: never away, a
failure while away, a failure reported after returning, the second failure believed,
leaving with nothing in hand, the next sentence, and leaving twice. Every sentence in
them is invented.

## 52. A keyboard with a microphone key: what the system allows

2026-12-25, at the user's word. On the phone a keyboard was refused the microphone
(section 51), and the user finds typing a sentence the app left unnecessary, so the
keyboard as built does nothing they want. They asked for the kind of keyboard that has a
microphone key to be looked into before anything is built. This is what was read that
day, kept apart by who wrote it, and one trial in a simulator. **Nothing was built in
the repository.** A trial on the phone followed the same evening and is at the end; it
was stopped the next morning, at the user's word, and section 54 has what was looked
into after it.

Everything was read through a fetch on 2026-12-25 and not in a browser. Apple's forum
shows a post's month and not its day.

### What Apple's engineers wrote

- **A keyboard may open its own app, and App Review allows it.** Forum thread 812091,
  "Activating a Container App from a Custom Keyboard Extension to Enable Continuous Voice
  Input While Preserving the Original Typing Context", January 2026, the answer by Ziqiao
  Chen, DTS Engineer, marked recommended. Of guideline 4.4.1, which says keyboards must
  not "Launch other apps besides Settings": "Here the guideline uses "other apps,"
  rather than simply "apps" or "any app." I believe that means to say that launching the
  container app is allowed. To make sure my understanding is correct, I've reached out
  my App Review colleague, and they've confirmed that launching the container app from a
  keyboard extension (to do something like barcode scanning) is allowed." Before that:
  "only the App Review team has the final answer". The way given is to go along the
  responder chain to the application object and call its
  `open(_:options:completionHandler:)` with the app's own URL scheme, which "works for
  me". **This rests on one reading**: the reviewing session's own fetch of the thread
  was refused. In thread 858612, November 2026, another DTS engineer answers the same
  question with a link to this answer and nothing else.
- **Nothing brings the person back.** The same answer: "There is no API for the
  container app to bring the host app back to the foreground automatically. However,
  after the container app is launched from a keyboard extension, the system shows a back
  arrow on the screen's top-left corner, which a user can tap to go back to the host
  app."
- **Full Access is needed to open the app.** A developer in that thread reports the call
  failing with error -54 on iOS 26 when Full Access is off, where it worked on iOS 18.
  The engineer: "I am pretty sure the change is intentional, because if you'd use the
  container app to gather information for a keyboard extension, you will most likely
  need to go with an app group container, which requires the keyboard to have full
  access."
- **A keyboard cannot tell which app it is typing into.** Thread 826851, June 2026,
  Quinn, DTS Engineer: "No." to whether a keyboard has a public way to identify its host
  app, and "No." to whether the app can tell who opened it. That this stopped working in
  iOS 26.4 is the poster's account and the thread's title, not the engineer's words.
  Read twice, by both sessions.
- **A keyboard has no microphone, still.** Thread 854736, November 2026: a DTS engineer
  quotes the guide below, says it "was written for iOS 8, so its wording is dated", and
  knows of no API since that changes it.

### What Apple's documents say

- The archived App Extension Programming Guide, on custom keyboards, updated 2017-10-19:
  "Custom keyboards, like all app extensions in iOS 8.0, have no access to the device
  microphone, so dictation input is not possible." And: "By default, a keyboard has no
  network access and cannot share a container with its containing app."
- `NSExtensionContext.open(_:completionHandler:)`: "Each extension point determines
  whether to support this method, or under which conditions to support this method. In
  iOS, the Today and iMessage app extension points support this method." So it is not
  the way for a keyboard, and the answer above does not use it.
- `AudioRecordingIntent`, iOS 18: "you must start a Live Activity when you begin the
  audio recording and keep it active as long as you record audio. If you don't start a
  Live Activity, the audio recording stops." Nothing says where it may be run from.
- The `audio` background mode: "The app plays audible content in the background."
  Recording is not mentioned.
- App Review guideline 2.5.4: "Multitasking apps may only use background services for
  their intended purposes: VoIP, audio playback, location, task completion, local
  notifications, etc." The page came back cut short before 4.4.1, so that guideline is
  quoted here only as the engineer quotes it.

### What developers wrote

None of this is Apple's word.

- **An app in the background cannot begin a recording.** Thread 815725, February 2026:
  an `AudioRecordingIntent` run from Shortcuts or the Action button fails with "Target is
  not foreground", and a reply says a session has to be begun on the screen, after which
  it can be paused and resumed. The open-source projects that keep the app listening all
  make the first sentence a trip to the app, and one says in words that its session
  cannot be begun in the background.
- **So an app that is to record on demand keeps a session open.** The projects that do
  it (ezra, stella, and verborra, which is a plan in an issue and not yet a program)
  hold a recording session and the `audio` background mode for a time after the last
  sentence: a minute by default and an hour at most in ezra, five minutes to an hour in
  the other two. Ezra says the orange dot shows throughout. Ezra and the plan show a
  Live Activity with a stop button. In
  thread 800500, September 2025, a developer reports the app "sometimes paused or killed
  after a few seconds"; nobody answered.
- **A keyboard that tries to record is refused or ended.** Parakeet-keyboard gives the
  system's words, "is an extension and doesn't have entitlements to record audio";
  ios-keyboard-dictation says that the audio engine in a keyboard tends to get the
  extension killed.
- **A hidden web view records where the keyboard cannot.** Three projects
  (ios-keyboard-dictation, parakeet-keyboard, muesli-ios) put a web view one or two
  points across, all but transparent, in the keyboard; its page asks for the microphone
  and WebKit captures under the app's permission. Parakeet-keyboard ran it on iOS 27.2
  and measured about 177 MB allowed to the keyboard there; a forum post says 30 to
  48 MB. Its stated weaknesses, all parakeet-keyboard's: a host app playing video can
  hang the capture with no error, the system takes back the web view's process while the
  keyboard is hidden, and "Not tested with App Review". Stella, which keeps the app
  listening instead, left it out in so many words: "App Review risk".
- A developer in thread 826851 says of the automatic return that "apps like letterly and
  typeless are doing it". That is all that was found about that product.

### What the press and a product's own pages say

- Cult of Mac, 2026-11-22: Raycast shipped dictation inside the keyboard on 2026-11-19,
  and Function, Aqua Voice, Superwhisper, Granola and Wispr Flow followed. It is done
  with a "tiny, nearly invisible web view", is "not an official API", and could stop
  working "with the next iOS update". And of iOS 26.4: Apple "stopped letting keyboards
  see which app they're running in", so that "you had to swipe back to the app
  yourself."
- KeyboardKit, a library for keyboards, in its release note of 2026-01-09: "The keyboard
  only opens the main app to start dictation, after which it keeps an active connection
  and performs dictation in the background". An article on dev.to, 2026-11-21, says it
  has since added the web view as an experiment with that kept behind it, and that its
  announcement expects Apple may end it in a release or refuse keyboards that declare
  the microphone. That announcement was not read; this is the article's account of it.
- MacStories, undated, about 2016, giving Apple's reason: "not to allow microphone
  access for extensions (like these keyboards) because iOS has no way to make it clear
  that the phone is listening."
- Wispr Flow's help, two pages: the keyboard normally "records in place"; with that off,
  with the app already running in the background, or in Lockdown Mode, the key opens the
  app, which sends the person back when it can tell where they came from, and otherwise
  "shows manual return instructions", a swipe right along the bottom edge. A recording
  goes on for three seconds after the keyboard is hidden and is typed only if the person
  is back in the same app in that time.

### The three shapes

**A. A trip for each sentence.** The key opens the app, already listening. The person
speaks and presses the system's back arrow; the sentence is recognised as the app leaves
the screen and the keyboard types it. Two presses. It needs a URL scheme, the open call,
and the keyboard typing a sentence that it asked for, with nobody pressing. Nothing
listens off the screen and the keyboard holds nothing more than it does. Its costs: a
URL that makes the app listen can be opened by anything, and a sentence typed without a
press goes into whatever field has the keyboard on return.

**B. The app stands by.** After one trip the app keeps the microphone open off the
screen for some minutes, and the key starts and stops a sentence with no trip. Its cost
is that: the microphone open while the app is not on the screen, the orange dot lit, a
background mode documented for playing sound.

**C. The keyboard records through a web view.** No trip and no app running. Its costs:
it is no API and may end with any release; the recogniser and the whole pipeline move
into the keyboard, which holds nothing of them now; and a web engine sits in a keyboard
that has no network code. One sentence through the pipeline peaks at 26 MB on the Mac,
by `/usr/bin/time -l` on the debug command-line build, so it would probably fit.

The recommendation put to the user is A. Both of its doubtful steps have an Apple
engineer's written word, it keeps every promise as it stands, and the products that
record in the keyboard keep A for when they cannot. The choice is theirs.

### In a simulator

A copy of the sources outside the repository, changed for the trial: the app given a
URL scheme and made to leave a fixed sentence, 這是試驗句, when opened by it; the
keyboard made to open the app by the way above when a file asks, as nobody can press a
key there, and to type that sentence by itself when it is waiting. A second app with one
text field stood in for somebody else's. iPhone 17, iOS 27.3, twice, the same both
times:

- The application object was found eight steps along the responder chain from the
  keyboard's view controller, and `open` answered true.
- The app came to the front with the scheme in hand, and **the system drew its back
  arrow with the other app's name at the top left**, as the engineer says.
- Brought back to the other app, the keyboard was up in the field, the same process as
  before, and typed the sentence once. Leaving and returning again typed nothing more.
- The open call compiles in a target built with `APPLICATION_EXTENSION_API_ONLY`.

**This is a simulator's answer.** It reported Full Access as off and opened the app and
shared the folder all the same, which a phone is said not to do. The return was made
from the Mac, not by the arrow, which nothing here can press. No sound was involved.

### On a phone: the trip, tried

2026-12-25, the evening. The user chose A, and agreed to a trial build on their phone
that would be replaced afterwards. It was built from a copy of the sources outside the
repository, with the same identifiers and the same two profiles as the first build, so
nothing new was registered with Apple. What it adds: a URL scheme; two keys on the
keyboard, 試驗一, which opens the app and has it leave a fixed sentence, and 麥克風,
which opens the app already listening; the app leaving a sentence for the keyboard with
nobody pressing 交給鍵盤, marked as asked for, when the keyboard was what opened it;
the keyboard typing such a sentence when it comes up; and a record that both programs
write, of times, counts and codes and never a word.

**The record could not be fetched from where it was first written.** `devicectl device
copy from` reaches the shared container, and answered that the folder the sentence
waits in is outside what the container's access policy allows (error 11007). `Library`
in that container, and what is under it, may be copied. A second trial build wrote the
record under `Library/Caches` and moved what the first had written, and it was read
whole. Two things follow that outlast the trial: a paired Mac cannot fetch the waiting
sentence with that command, and a program here can leave a record that is read without
root, which the system's log cannot be (backlog P12).

#### The fixed sentence, three times

By the user's account the app came up, the arrow was there, and the sentence appeared
by itself. By the record, the same each time:

- Full Access on, the shared folder there. The application object was found eight
  steps along, as in the simulator, and `open` answered true.
- The sentence was typed at the moment the keyboard came up again in the other app,
  0.3 to 0.4 s before the system told the keyboard that its host was active.
- **The keyboard is not one process.** The first time the user stayed in the app 23 s,
  and the keyboard that came up afterwards was a new one. It typed the sentence all the
  same, because that it had been asked for was in the file and not in the keyboard's
  memory. Over the evening the keyboard was four processes. Nothing A needs may be kept
  in the keyboard's memory.
- The system does tell a keyboard about the app it is in: that it will resign, has gone
  to the background, will come forward and is active all arrived, not every one every
  time and some of them twice.
- The app's own word that it has left the screen comes 0.5 to 0.7 s after the keyboard
  is already up in the other app, five times of five. Anything timed from it is late by
  that much.

#### A sentence said, twice, and what was not tried

| | short | long |
|---|---|---|
| from the app being opened to listening | 148 ms | 113 ms |
| recorded | 5.6 s | 61.1 s |
| recognised in | 0.49 s | 2.20 s |
| characters | 6 | 216 |
| the app when the engine answered | on the screen | on the screen |
| attempt | first | first |
| from the sentence being left to typed | 1.7 s | 7.9 s |

Both were typed by themselves when the keyboard came up, with nobody pressing 交給鍵盤,
which the user confirmed for each. From a cold start the app was listening 234 ms after
it was opened and 0.7 s after the key was pressed; that recording was 6.2 s with a
loudest sample of 0.0037, the engine answered that it heard nothing, and nothing was
typed.

**Neither was the two-press journey.** In both the recording had ended, and the engine
had answered, while the app was still on the screen: the recording ended about 2 s and
10 s before the keyboard was back. The limit did not end them, at 5.6 and 61.1 s of 120, and leaving
did not. The record has no line for what ends a recording, which is a gap in the
trial; the times fit the app's own button, pressed before the arrow. So what was tried
is three presses, and **whether a sentence is recognised once the app has left the
screen is as open as it was.** Every time the app left the screen in this record it
was idle.

Of the long one the user said some characters seemed to be missing, and not where. The
record cannot say: it has counts and no times within a recording. 216 characters in
61 s is 3.5 a second, which settles nothing. What would tell is where each piece the
recogniser reported lay in the recording, and the gaps between words.

#### A keyboard recording, nine times

試鍵盤錄音, pressed nine times, answered the same each time: permission granted, the
audio session's category set, the session made active, an input found, and then
refused at the start of the audio engine with code 2003329396, which is the four
characters `what`, the audio session's unspecified error. No frame arrived. This is
the step and code section 51 was waiting for.

#### The rest of that evening's record

Fifty-seven lines were written after the record was first copied, at 19:30, and were
read the next morning.

- 試鍵盤錄音 five more times, the same step and the same code: fourteen of fourteen.
- 試驗一 once more. The sentence was typed 0.1 s after the app left it and 0.3 s
  before the keyboard went away, with the app already coming to the front: six typed of
  six, and this one at the start of the trip, not at its end, where the person does not
  see it go in.
- 麥克風 once more: listening 125 ms after the app was opened, and ended 2.5 s later
  with the app on the screen. The engine answered that it heard nothing, the loudest
  sample 0.0022, and nothing was typed. **Three dictations were begun by the key, and
  none was recognised with the app off the screen.**
- **The trial build writes a line with the time whenever the keyboard comes up or goes
  away**, in any app, for as long as it is on the phone. Two such pairs later that
  evening have nothing to do with a trial. The line has no word in it and no app's
  name. The user was told the next morning.

#### A third build, and the trial stopped

The record had no line for what ends a recording, and none for where in a recording
the recogniser's pieces lay. A third trial build writes both: the button, the limit, an
interruption and a change of the way in each leave a line, and so do the times of the
pieces and the longest gaps between them, as figures. It was installed on 2026-12-26 at
10:34 and has not been run.

What the user said that morning, having made the trip the evening before:

- **They pressed the app's button before the arrow because they took it for the way to
  finish.** The screen the key opens is the app's ordinary one, with its large button,
  and it reads as "stop first, then go back". That is the third press, and it is the
  screen's fault and not theirs. A screen opened by the key needs no button that looks
  like the way to finish: one line that points at the system's arrow, and a small way
  to discard.
- They asked for a return button of the app's own in place of the arrow. There is
  none to make: the engineers' answers above are that nothing brings the host app back
  and that the app cannot learn who opened it. In A the arrow already is the one press
  that ends the sentence and returns.
- They do not find the trip good, and asked why the microphone cannot be had where
  the keyboard is when another product has it.

**The trial is stopped until they have chosen what they want, and nothing more is
installed meanwhile.** The two-press journey, 麥克風 and then the arrow with nothing
else touched, has still not been made by anybody.

### What could not be read

Forum threads 836958 and 826462, refused for too many requests; thread 836168 and a
Swift forums thread on the automatic return, gone. Apple's guidelines page past its
first third. Nothing of Typeless's own.

### What is not known

- Whether a sentence is recognised once the app has left the screen. The app asks for
  the time and tries again on return; nobody has seen it work, and the trial on a phone
  did not come to it in three dictations.
- Whether a sentence typed at the start of a trip, as the sixth fixed one was, is a
  thing A would ever do: there it is typed on return, and this was a sentence left the
  moment the app opened.
- Where the long dictation lost characters, if it did.
- Whether the field ever has to be touched on return. In six trips the keyboard was up
  again each time, and the user said of each sentence that it appeared by itself; the
  record cannot say what was touched.
- For C: whether it works on this phone, whether the recogniser can be used from inside
  a keyboard, and how much memory a keyboard is allowed here.
- What Apple makes of B or of C. Nothing read has Apple saying either is allowed, or
  that it is not.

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

## 54. An app that stands by behind a picture-in-picture window

2026-12-26, at the user's word. Having made the trip of section 52 they said it is not
good, and asked why another product has the microphone where the keyboard is. A page of
that product's own says how, in its own words, and they asked for it to be tried. This
is what was read that day, kept apart by who wrote it; a probe built outside the
repository; and what the probe did in a simulator. **Nothing here ran on a phone, and
nothing was built in the repository.** Section 53 is on `main`.

Everything was read through a fetch and not in a browser. **Apple's forum refused every
fetch from this session that day**, as too many requests: threads 841057, 836168,
843118, 793010, 120038, 762705 and 776124 were not read. Of threads 815566, 855269,
821235 and 23355 only what a search tool said of them was seen, a title or a sentence,
and nothing is taken from that here. One thread, 775077, was read by the reviewing
session through a fetching agent and is given below as it was passed on.

### What the product says of itself

Typeless's release notes, the entry dated "June 8, 2026", "iOS app V1.9.0", under
Picture in picture:

- "With Picture in picture mode, you can start speaking right away without switching
  apps to turn on your microphone."
- "Typeless stays off-screen, and your microphone only turns on when you speak to save
  battery."
- The steps it gives: "Tap the toggle on the Home tab to turn on Skip app switching."
  "Drag Typeless off the left or right edge of the screen to tuck it away." "Open any
  app and tap a text field to show Typeless keyboard." "Tap the Speak button, and your
  mic turns on only when you're speaking."

This page is all of Typeless that was read: not the app, its screens or its code.

### What Apple's documents say

Apple's reference pages on picture in picture, read as the text the documentation site
serves. Every quotation but the first was found again word for word by the reviewing
session's own fetch; the first is on a page that fetch did not read, and was fetched a
second time from here.

- The class's own page, `AVPictureInPictureController`, in its overview: "To use
  Picture in Picture, you need to configure your app to support background audio
  playback."
- "Adopting Picture in Picture in a custom player": "To participate with PiP in iOS and
  tvOS, customize your app's audio playback capabilities by configuring its audio
  session and background modes." And: "The system supports displaying content from an
  AVPlayerLayer or AVSampleBufferDisplayLayer in a PiP window." And, in a note marked
  important: "Only begin PiP playback in response to user interaction and never
  programmatically. The App Store review team rejects apps that fail to follow this
  requirement."
- "Adopting Picture in Picture for video calls": "In iOS 15 and later, AVKit provides
  PiP support for video-calling apps, which enables you to deliver a familiar
  video-calling experience that behaves like FaceTime." "The PiP window doesn't receive
  touch events when you use AVPictureInPictureVideoCallViewController, so you can't
  customize the window's user interface by adding buttons." "By default, PiP starts
  when a user moves to the background if your source view is full-screen, or you set
  canStartPictureInPictureAutomaticallyFromInline to true."
- That property's page, `canStartPictureInPictureAutomaticallyFromInline`: "Only set
  this value to true for content that you intend to be the user's primary focus."
- The video-call page again, not quoted: an entitlement is asked only for the camera,
  and only where the app is built for a system before iOS 16.
- **No page read says that an app goes on running while its window is up**, which is
  what the whole shape rests on. Two pages guessed at were not there: the audio
  session's error for a recording that cannot start, and the interface guidelines on
  picture in picture.

The SDK's own header on this Mac, `AVPictureInPictureController_VideoCallSupport.h` in
the iOS 27.3 SDK, says more than the pages do:

- Of the video-call view controller: "This class must only be used when a video call is
  active. When a video call ends, set `AVPictureInPictureController.contentSource` to
  `nil` or to another content source."
- "Note that even when Picture in Picture is active, the device may be locked or Picture
  in Picture may be stashed off screen. In such cases, the camera will be unavailable
  until the device is unlocked or Picture in Picture is unstashed." It says this of the
  camera and nothing of the microphone.
- Of the start as the app is left: "This property must only be set to YES for content
  intended to be the user's primary focus."

App Review's guidelines, read the same day:

- 2.5.4: "Multitasking apps may only use background services for their intended
  purposes: VoIP, audio playback, location, task completion, local notifications, etc."
- 2.5.14: "Apps must request explicit user consent and provide a clear visual and/or
  audible indication when recording, logging, or otherwise making a record of user
  activity." "This includes any use of the device camera, microphone, screen
  recordings, or other user inputs."
- 4.4.1, which section 52 had only as an engineer quoted it, in full. Keyboard
  extensions must: "Provide keyboard input functionality (such as typed characters);"
  "Follow Sticker guidelines if the keyboard includes images or emoji;" "Provide a
  method for progressing to the next keyboard;" "Remain functional without full network
  access and without requiring full access;" "Collect user activity only to enhance the
  functionality of the user's keyboard extension on the iOS device." They must not:
  "Launch other apps besides Settings; or" "Repurpose keyboard buttons for other
  behaviors (such as holding down the "return" key to launch the camera)."
- How far these three can be trusted to the letter: this session's fetch read the
  first 79,870 characters of the page's 114,387 word for word, and by its report all
  three were in that part. The reviewing session's fetch found 2.5.4 word for word and
  got 2.5.14 and 4.4.1 only as a summary, which agreed. So 2.5.14 and 4.4.1 rest on one
  word-for-word reading.
- Neither "Picture in Picture" nor "PiP" is in the part read word for word. The rest
  of the page, about the last third, came back only as a summary, which had neither.

### What Apple's engineers wrote

One thread, **as passed on by the reviewing session, which read it through a fetching
agent**. Thread 775077, "Error 561145187 - Recording audio from keyboard extension";
that code is the four characters `!rec`. Two replies carry Apple's badge, "Apple Staff,
Engineer", neither marked DTS:

- February 2025: "Are you configuring open access and indicating dictation support?"
  and "If you are already doing the above and are still getting a `!rec` error, then
  please use Feedback Assistant to submit a bug report and please post here the FB
  number for my reference."
- April 2025: "Are you setting the value of `RequestsOpenAccess` in your Info.plist to
  true?"

**That reads as though a keyboard with open access, saying it has dictation, were
expected to record**, which goes against the guide of 2017 and the engineer of thread
854736 (section 52). The keyboard here had open access and was refused fourteen times
of fourteen, with a different code, `what`, and it never said it has a dictation key.
The one public way to say so is `UIInputViewController.hasDictationKey`, whose header
says only that the system's own dictation key is then disabled. The probe below has a
switch for it.

Nothing was read in which Apple says an app behind a picture-in-picture window may
start a recording, or that it may not.

### What developers wrote

None of this is Apple's word, and of every one only prose was read: a pull request's
or an issue's description, a README. **No code.**

- **type4me, pull request 403**, dated 2026-10-31, on an iPhone 17 Pro with iOS 27.0.1:
  the public video-call source with an empty view controller of 300 by 0.1 points;
  "every press opens the mic from the background in 72–99 ms with no jump"; "The orange
  indicator shows only while recording."; "No private API is involved." An earlier
  attempt through a private call crashed the phone's home screen.
- **dictus-ios, issue 430**: the maintainer's reading of the system's log while
  Typeless ran, 2026-10-24, iOS 27.0.1. The same process throughout and no relaunch;
  the screen never leaves Notes. At rest the audio session's category is for playback,
  its mode for film, the session not active, no orange dot. On a press it becomes
  play-and-record and is active in about 85 ms; input starts from the background with
  no `!rec`, about 0.3 s from press to input. On stop it is made inactive and the dot
  goes. One log line names "com.apple.pegasus.pictureinpicture". The issue says of its
  own account that the architecture "is not confirmed".
- **dictus-ios, pull request 799**, another way altogether: the engine and the session
  kept running for ten minutes with the input muted by
  `AVAudioApplication.setInputMuted`. "The input I/O stays powered for the 10 idle
  minutes, muted". "Not done, on purpose: no PiP, no `splitEngines`, no session
  category change." Ten starts of ten in 47 to 113 ms; other ways it tried were
  refused at the start of the audio unit with `what`, the code the keyboard here got.
  **Issue 809** has its cost: other apps' music stays quieter the whole time. It says
  of Typeless that "every recording start makes a small, unpleasant audio artifact".
- **utter, pull request 121**, on an iPad mini with iPadOS 27.2: "control without PiP
  suspends within seconds while PiP stays alive for the full five-minute idle." Another
  app's window takes the place of this one.
- **chirp, pull request 371**: a status card drawn into the window through
  `AVSampleBufferDisplayLayer`; "iOS starts PiP only straight from a tap". By its own
  account not run on a device.
- Read as well, and none of them saw a recording begin in the background on a real
  iPhone: justspeaktoit issue 1469, avibe pull request 3978, yet-another-dictator-ios
  pull request 9, and the README of local-typeless.
- Of App Review and this window used for something that is not film: Pop Out Timer,
  by a blog's account of 2020-09-30, was refused "for undocumented and arbitrary
  reasons", and was in the store on 2021-01-04 after "a stressful 4 months".

### The shape, and what it costs

The app puts up a picture-in-picture window, which the system keeps on the screen over
other apps, and by the two developers' reports the system then leaves the app running.
The keyboard's key asks the app to listen; the app opens the microphone, and closes it
when the key is pressed again. Between sentences nothing listens. It is shape B of
section 52 without B's cost, the microphone open the whole time.

- **It is a window made for film, used for something else.** Apple's pages say what it
  is for and nothing about this. It may be refused if the app is ever sent to the
  store, and it may stop working with a release.
- The first sentence is still a trip, or a visit to the app to switch it on.
- A window stands on the screen in every app while it lasts. It can be pushed off the
  edge; whether the microphone still opens then is not known, and the header says the
  camera does not.
- **What asks the app to listen must be something only the keyboard can make.** A
  notification between processes can be posted by any app on the phone. So it says
  only "look", and what the app acts on is a request in the folder the two share: a
  few seconds old at most, and removed before it is acted on, so that it is good once.
  The same holds for A's address, which anything can open.
- **A keyboard is not always told that it has gone.** The app it is in can be ended
  under it. So while the app listens for a keyboard, the keyboard says every second
  that it is still in a window, and the app ends the recording three seconds after the
  last such word, keeping the sentence in the app and typing it nowhere.

`HandoffStore` is as it was: one sentence, taken once.

### The probe

Built from a copy of the sources outside the repository, on top of the third trial
build, with public calls only. It was signed for the phone with the same two profiles
and **not installed**; `audio` as a background mode is in that copy's Info.plist and
nowhere else.

- 開始待命 in the app puts up the window, which reads SayingType and 待命中, 聆聽中 or
  辨識中: it is shown for what it is. After a trip made by the keyboard's key the
  window goes up by itself as the app is left.
- Two ways to make the window. The first draws its own frames into a sample-buffer
  layer. The second is the video-call source, which the header says is only for a
  call: it is behind a switch that is off, is off again at every start, and is for
  when the first fails. The record says which was in use.
- Between sentences the audio session is set for playback and is not active. For a
  recording it is made active, first as record with the measurement mode and then, if
  that is refused, as play-and-record; afterwards it is made inactive.
- A request is honoured only from the shared folder, at most five seconds old, removed
  first, and only while the window is up. The address listens only with such a
  request.
- It ends itself five minutes after the last sentence, or after it began.
- A switch, off, for the keyboard to say it has a dictation key, after which the
  keyboard's own recording is tried as in section 52.
- A record of times, steps and codes, with a line every thirty seconds while it stands
  by. No word.

### In a simulator

The iPhone simulator answers that picture in picture is not supported. An iPad mini's
does, iOS 27.3, and there:

- The window was up 0.6 s after it was asked for, by either way, and was photographed
  over another app with the sentence in that app's field.
- From the key to the keyboard knowing that the app is listening: 8 to 17 ms, five
  runs. The request was at most 5 ms old when taken. On the second press the sentence
  was left and typed in place within 0.1 s.
- Refused, each with its line in the record: the address opened with no request; a
  fresh request with no window up; a notification with no request; a request 10 s old.
  One 2 s old was taken, as meant.
- Left alone it wrote a line every thirty seconds and ended itself at 300 s.
- With the app under the keyboard ended while the app listened, the recording was
  ended 3.9 s after the keyboard's last word, and nothing was typed. Before that check
  was written the app went on listening with nobody to stop it.

**None of that is the question.** An iPad shows both apps as windows, so the app was on
the screen throughout. The words were given to the app and not recognised, and the
microphone was never opened.

**A slip, and what was done.** A simulator has no recogniser, so the app was given its
words in order that the rest could run. That took it one step further than any
simulator run before, to the microphone, which in a simulator is the Mac's: macOS put
its question about the microphone on the screen of the person at the Mac, who was out.
It was not answered from here; the simulated apps were stopped, and with words given
the app no longer asks for the microphone at all. Nothing was recorded.

### What is not known

All of it is the phone's to answer:

- Whether a request is acted on with the app off the screen and its window up.
- Whether the microphone opens then, by which of the two ways, and how long it takes.
- Whether the recogniser answers off the screen, which section 52 left open as well.
- Whether it works with the window pushed off the edge.
- Whether the orange dot is lit only while a sentence is said, whether a start makes
  a sound, and what music playing in another app does.
- Whether the system starts the first kind of window at all for frames that are not
  film, and whether the second is needed.
- Whether a keyboard that says it has a dictation key may record.
- What Apple makes of any of it.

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

## 56. Standing by, on a phone: two trials, and what was built

2026-12-26, in the evening. The probe of section 54 went onto the user's phone, left
the microphone open, was mended the same hour, and then worked; the user said to build
it. This is what the two trial builds did, read from the record each kept (times,
steps and codes, never a word), and what is in the repository now. **The trial builds
were never in the repository. What is in it went onto the phone that night and was
tried, and the three things the user said of it are all that is known of that.**
Sections 53 and 55 are on `main`.

### The fourth trial build: the window went, and the microphone stayed open

Installed at 19:47:51. It is the probe as section 54 describes it: between sentences
the audio session was set for playback, and for a recording it was made a record-only
one. By the user's account the small black window came up and said 待命中; they
pressed the key in another app and spoke; the orange dot came on; nothing was typed;
the keyboard went on saying 辨識中 after they pressed stop; and the words came only
when they went back to the app and pressed stop there.

The record says why. Four recordings were begun by the key with the window up, at
20:09:52, 20:10:28, 20:12:02 and 20:31:22.

- Each request was taken 2 to 5 ms old with the app off the screen, and the app was
  listening 121 to 180 ms after the keyboard asked. **That much worked the first
  time**: a request is acted on off the screen, and the microphone opens there.
- **0.7 to 0.8 s after the record-only session went active, the system said a window
  was no longer possible and the window was gone, four times of four.** The record
  says `closed by the person or the system`; nobody had touched it.
- The probe obeyed a request only with the window up, a stop like a start. So every
  stop was refused, four of four, with `not standing by, nothing done`, and the
  keyboard, which had sent it, said 辨識中 and waited.
- The first recording ended when the user, having gone to the app, left it again: 23
  characters. The second and the fourth ended at the app's own button: 15 and 20
  characters, **typed by a keyboard that had reported 2.6 and 2.0 s before that it had
  gone away**, with the app on the screen. Into what they were typed the record cannot
  say, and the user did not say where the words appeared; they were told to look for
  stray characters.
- **The third was not gone back for. Stop was pressed 8.5 s in and refused, and the
  recording ran to the app's limit: the microphone was open for 120 s.** The
  recogniser heard words until 47.4 s, and 117 characters were typed at 20:14:05 into
  whatever field the keyboard was in by then, 114 s after the user had pressed stop.
  A thing said after stop was pressed was recorded, recognised and typed. Nothing
  left the phone. The sound was only ever in memory; the sentence went to the app's
  list, which went when the app was replaced, and through the one file to that field.
- The recogniser does answer with the app off the screen, which sections 52 and 54
  left open: 19.7 s of sound in 0.91 s, and 120 s in 2.58 s.

**This was the builder's fault and not the system's doing alone.** The patch had been
read before it was installed, and the rule "nothing is done without the window" was
taken for caution. It was the opposite for a stop: the one thing that must always be
obeyed was made to depend on the one thing the system could take away. The user and
the reviewing session were told as soon as the record was read.

### The fifth: one kind of session

Installed at 20:51:00, after the reviewing session had read the change. Three things
were different:

- **The audio session is play-and-record from the moment the app starts and is never
  another kind.** A recording makes it active and the end of one makes it inactive.
- A stop or a cancel is obeyed whenever a recording is in hand, whatever its age and
  whatever has become of the window.
- A recording the key began is watched by a clock of its own, which the window going
  does not stop, and is ended when the keyboard has said nothing for 3 s, or at 30 s
  whatever is said, a limit for the trial only.

The user tried it once: the window at 20:57:37, and two sentences in another app.

| | first | second |
|---|---|---|
| listening after the key | 191 ms | 178 ms |
| stop obeyed, request's age | 5 ms | 5 ms |
| recorded | 9.2 s | 4.6 s |
| recognised in, off the screen | 0.79 s | 0.34 s |
| typed after the stop | 1.0 s, 24 characters | 0.5 s, 21 characters |

The window stood through both and was still up when the record was copied, 153 s
after it went up. Their word was that it seems to work. **Two recordings is all that
"a play-and-record session keeps the window" rests on.** Never exercised on the phone
in either trial: the watch, a cancel, a sentence that comes late, the limit reached
through the key, the window closed by hand, the window pushed off the edge, and the
five minutes.

### What was built

In the repository, on `ios`, for the user's phone. The drawn-frame window only: the
video-call way of section 54 is not in it.

- **In the app, 鍵盤待命** is a switch on the main screen with the window's picture
  beside it and three sentences saying what it does. The window goes up only at that
  tap, which is Apple's rule and ours. It says SayingType and 待命中, 聆聽中 or
  辨識中. It comes down when the switch is turned off, when the person closes it, when
  the system takes it, or by itself after five minutes with no sentence
  (`StandingBy`).
- **The keyboard is one key**: a microphone and 麥克風, a stop symbol while it
  listens, no words of state. One line above it says what the window cannot: that the
  app is not standing by and where to switch that on, that Full Access is off, that
  the app did not answer, that the microphone would not open, that the sentence was
  kept in the app. With all well the line is empty. `KeyDictation` is the key's
  decisions and is tested as a value.
- **A press is a file and a "look"** (`KeySignal`). The keyboard writes a request,
  start, stop or cancel, with a press's own identifier, into the folder the two share,
  and posts a notification that says only to look. The app takes the request, removing
  it first, and `KeyAnswer` says what is done: **a start only if it is at most 2 s old,
  the app is idle, the window is up and the recogniser is ready; a stop or a cancel
  whenever a recording is in hand, whatever its age.** Nothing in the app answers an
  address, and the keyboard has nothing that opens an app.
- **The app says what it is doing** in a second file, with the press it is doing it
  for, and the keyboard believes `listening` or `refused` only of its own press. The
  keyboard reads it twice a second while it is up; a state over 2.5 s old is nobody's.
- **Leaving ends it.** When the keyboard goes off the screen or its app leaves the
  front it sends a cancel: a recording is ended and recognised and the sentence stays
  in the app, and a sentence already left is withdrawn. If the cancel never arrives,
  the app ends the recording when the keyboard has said nothing for 3 s (`KeyWatch`),
  on a clock that belongs to that recording alone.
- **The sentence is typed only where it was asked for.** The app leaves it for the
  press that asked, only while that keyboard is still saying it is there; the keyboard
  types it only if it answers its own press, within 6 s of the stop, while on the
  screen. The app removes what is not taken 7 s later, holding background time until
  it has, and clears the folder when it starts. `HandoffStore`'s backstop is 30 s
  where it was ten minutes, because nobody carries a sentence across by hand now.
- **Gone with the trial**: 貼上剛才那句, 試鍵盤錄音 and `MicrophoneProbe`, the
  keyboard's declaration that it wants the microphone, and the app's 交給鍵盤, which
  nothing on the keyboard could have taken. 複製 stays. No record of times is kept:
  the system log has counts, codes and times, and the keyboard writes nothing there
  when it comes up, only when a sentence is typed or something fails.
- A recording the key began has the app's limit, 120 s. The app's own button is as it
  was, and a recording begun on its screen still ends when the screen is left.
- The app declares the `audio` background mode, which a window of this kind needs,
  and the keyboard no longer says it wants the microphone.

### What was checked

- `./Scripts/test.sh`: the phone's decisions are 96 tests in 9 suites, of which the
  key, the request, the watch and the five minutes are new. All of it passes, with
  the rest of the package. `./Scripts/lint.sh` passes.
- It compiles for a phone, signed by nobody, for debugging and for release, with no
  warning from these sources. Built for release the app is 5.0 MB, of which the
  keyboard is 0.5 MB, where they were 4.4 MB and 340 KB in section 51.
- In a simulator, under the placeholder identifier, with nothing pressed and **the
  microphone never asked for**: the main screen on a simulated iPhone, which has no
  such windows, where the switch is disabled and a line says so; the same on a
  simulated iPad, with the window's picture saying 沒有待命; the keyboard in the
  app's own field, with its one key dimmed and the line about Full Access.
- The running app in that simulator was given what it must not act on. A sentence, a
  request and a keyboard's word left in the folder before it started were gone once it
  had; a "look" with no request did nothing; a fresh start with no window up, a stop
  and a cancel with nothing in hand, a start 10 s old and a file that is no request
  were each removed and not acted on, and the log named the reason for the three it
  has words for.

**What that does not reach**: every line that joins these values to the microphone,
the window and the text field. `DictationModel`, `Standby`, `KeyboardModel` and
`KeyboardViewController` have no tests; they were read through by the builder and
then by the reviewing session, and nothing else.

### On the phone

The build in the repository was installed over the fifth trial build at 21:41:59,
built for release from the reviewed sources without `-allowProvisioningUpdates` and
signed with the profiles already on the Mac, so nothing new was registered with Apple.
The user tried it the same night and said three things of it, at three times:

- **The orange dot came on and the sentence was typed, with some words misheard.**
- **With the window pushed off the edge of the screen the key still worked, and the
  orange dot went out after the stop.**
- **Having pressed the key in a note and begun to speak, they went to the home screen
  or another app without pressing stop: the orange dot went out, nothing was typed,
  and the sentence was in the app's list.** This is the case the fourth trial build
  failed.

How many sentences, how many times, and how many seconds the dot took to go out were
not reported. The build keeps no record, so there are no times, and **which of the
two ended that last recording, the keyboard's cancel or the app's watch, nobody can
know.**

### The window's size: read from the headers, not tried

After that try the user asked whether the window need be so large. What an app may
say about it was read in AVKit's headers, in the iPhone SDK of Xcode 27.3, and nothing
was built or run for it:

- `AVPictureInPictureController.h` has no property, method or delegate call about the
  window's size, scale or shape.
- `AVPictureInPictureController_AVSampleBufferDisplayLayerSupport.h`, the kind of
  window built here, mentions size once, in
  `pictureInPictureController:didTransitionToRenderSize:`: "This method is called when
  the system Picture in Picture window changes size." It tells the app the size, in
  pixels. It gives the app no say.
- `AVPictureInPictureController_VideoCallSupport.h`, the video-call kind, which is not
  built: "This view controller may set a custom `preferredContentSize` which will
  influence both the aspect ratio and the size of the Picture in Picture window."

So with a window of drawn frames the app has the shape of its picture, 480 by 180, and
nothing else. Whether another shape is given a smaller window is not in the headers.
By Apple's guide to the iPhone, as the reviewing session read it, a person can pinch
the window smaller and push it off the left or right edge of the screen. The user
pushed it off the edge, and the key still worked, as said above.

### What is not known

- **More of the build in the repository on a phone than those three reports.** How
  many sentences, how many times and how many seconds were not reported.
- **The watch by itself, with no cancel arriving.** A recording left without a stop
  was ended, and whether the cancel or the watch ended it cannot be told.
- Whether the window stays through a recording every time. Two of two.
- The window's own buttons. Its button for going back to the app is answered that
  there is nothing to restore, and standing by ends when the system says the window
  has stopped; its buttons for playing are answered that the picture is live and
  always playing. None of that has been pressed in what is in the repository.
- A locked phone, and a phone that locks itself in the middle of a sentence: the app
  cannot keep the screen awake when it is not on it, and a keyboard cannot at all.
- Music or a call in another app while standing by, and Bluetooth headphones, with a
  session that is play-and-record: whether the music stops at a start, whether it
  comes back, and whether headphones leave their music mode.
- Whether one frame would keep the window. The same picture is drawn again each
  second, because that is what stood.
- Battery, over an evening of standing by.
- Whether a stop pressed while the microphone is still opening is always obeyed. It
  is by the values; the phone opened in under 0.2 s both times.
- **What Apple makes of it.** A picture-in-picture window that shows no film, held up
  so that an app may listen, is not what the documentation describes the window for,
  and nothing here has been before App Review.

## 57. A better engine on the phone: what may run off the screen

2026-12-26, late in the evening, and nothing in it was done on a phone. Having tried
what section 56 built, the user said that some words were misheard, and then, as the
reviewing session relayed it, 「先量引擎」. The question, as that session put it: can a better
engine than the system's recogniser run on the user's phone, an iPhone 15 Pro Max
(`iPhone16,2`, 8 GB, iOS 27.3), **in the shape that is built**, where a sentence is
recognised with the app off the screen behind its window? **This step was reading and
the Mac only.** Nothing was installed or signed, no model was downloaded, nothing was
added to the package, and the user's bench recordings were not read: the audio is three
invented sentences in the fixture voice.

**The answer. Qwen3-ASR as this repository runs it cannot recognise off the screen: on
the graphics processor the system refuses it there, and on the processor it took 140 s
for one sentence. Whisper is not ruled out, on the processor alone or, with an
entitlement that iOS 27 newly asks for, on the Neural Engine. No phone has been asked,
and the trial that would ask one is at the end, as a thing not done.**

**The trial was made the next morning, and is section 60.** One run: on the phone's
Neural Engine Whisper recognised behind the window in a little over 2 s, with no
entitlement; on the processor alone it took over 6 s; and an empty Metal command buffer
was not refused there. The rest of this section is as it was written the night before.

### How this was read, and what each kind of sentence here is worth

Three kinds, kept apart in what follows.

- **Measured or read here.** Run on this Mac by this session, or read by it in a file on
  this Mac: the measurements, the phone SDK's headers, the packages' sources as pinned.
  The Mac is an M4 Pro, ten fast cores and four slow, 64 GB, macOS 27.4, Xcode 27.3
  (27C47) with Swift 6.4.4 and the iPhoneOS 27.3 SDK; mlx-swift 0.33.1 and
  argmax-oss-swift 1.1.0.
- **Fetched twice.** Apple's documentation pages are drawn by a script, and a plain
  fetch of one returns its title and nothing else. One agent of this session read each
  page through a tool that reported its text. A second, separately, fetched the JSON the
  page is drawn from (`developer.apple.com/tutorials/data/documentation/` and the page's
  path, with `.json`) and was asked of each sentence whether it was there word for word.
  Every sentence below that is marked fetched twice came back so, and is written with
  the page's own apostrophes and quotation marks. Nobody here saw the pages in a
  browser.
- **Only read.** Four agents read the web: Apple's other pages and its forum, the
  makers' pages and data for WhisperKit, MLX and Qwen3-ASR, and what developers have
  reported in public issue trackers. They were told to quote word for word, to give the
  address, to say when a thing was not found, and to put no name of a person or of this
  project in a search. What they brought is written below as a report, with where it was
  read. Where a quotation is marked *(copy)*, this session found it afterwards in the
  copy of the page that the agent had saved; the rest was not checked. A developer's
  report is one person's account of one device.

### The reviewing session's seven questions, in a line each

1. How much memory the phone gives an app: Apple publishes no number; developers report
   about 3.3 GB, and about 6 GB with an entitlement; off the screen nobody has measured.
2. The graphics processor off the screen: refused, by Apple's documentation, with no
   exception stated for a picture-in-picture window.
3. Whisper: the best model its makers list for this phone is 627 MB; Core ML may use the
   processor in the background, and from iOS 27 the Neural Engine only with an
   entitlement.
4. A smaller Qwen3-ASR: there is one, 1.0 GB at 8 bits, in a form this engine should
   load; it meets the same refusal.
5. Whether the two engine targets compile for a phone: both, as they stand.
6. Time and memory on the Mac: the table below.
7. How a model would reach the phone: in the bundle, copied from the Mac, or downloaded
   by the app; 0.6 to 2.5 GB.

### The graphics processor: refused to an app that is not in front

Apple, "Preparing your Metal app to run in the background"
(`developer.apple.com/documentation/metal/preparing-your-metal-app-to-run-in-the-background`),
fetched twice:

- "iOS and tvOS restrict a background app’s access to the GPU, to guarantee foreground
  app performance. If a Metal command queue tries to schedule command buffers after the
  app moves in the background, the system prevents those commands from executing."
- "After your app moves into the background, if Metal sees a new command buffer from
  your app, it returns an error, rather than scheduling the command buffer."

The page names the error by what to check, a status of `error` and an error of
`notPermitted`, whose own abstract is "An error code that indicates a process doesn’t
have access to a GPU device." **It states no exception, for background audio, for
picture in picture or for anything else, and it does not say that the app is ended.**
Read here, in the SDK's `Metal.framework/Headers/MTLCommandBuffer.h`:
`MTLCommandBufferErrorNotPermitted = 7`, "This process does not have access to use this
device."

MLX does its arithmetic in Metal. Its own page on iOS, read here in the pinned sources
(`Source/MLX/Documentation.docc/Articles/running-on-ios.md`), speaks of memory and of
the simulator, which MLX cannot use, and says nothing of an app that is not in front.

Only read, what developers report:

- MLX's examples, issue 230 (`github.com/ml-explore/mlx-swift-examples/issues/230`): a
  crash on going to the background, "[METAL] Command buffer execution failed:
  Insufficient Permission (to submit GPU work from background)
  (00000006:kIOGPUCommandBufferCallbackErrorBackgroundExecutionNotPermitted)", and a
  maintainer's advice to finish what is outstanding before the app leaves the screen.
  (Section 62 read what the pinned mlx-swift does with such a failure: it hands it to a
  handler and ends the program only when none is set, as none was there.)
- Flutter, issue 158913 (`github.com/flutter/flutter/issues/158913`): a
  picture-in-picture window with a view drawn by Metal in it, the app sent to the Home
  Screen, and the same error "all the time"; a plain label in the same window went on
  updating. That is drawing and not arithmetic, and whether the audio mode was on is not
  said. **It is the one report found of Metal inside such a window.**
- whisper.cpp, issue 3531, and llama.cpp, pull request 20306: going to the background
  during Metal work aborted the program, on iOS 26.2.
- Apple's forum, thread 765376: Apple's own sample for analysing sound "with background
  modes set", and the same error when the phone locks or the app goes to the background.
  The thread never says which mode.
- A third party's notes on Qwen3-ASR on an iPhone
  (`github.com/luokelabs/luoke-research`, notes LN-0008 of 2026-12-14 and LN-0019),
  which this session read in the saved copy: a 12 GB iPhone 17 Pro Max on iOS 27.2.1,
  the screen locked under a silent audio keep-alive, and MLX on the graphics processor
  "Terminated after ~15 s", "on its first background GPU submission".

**Not found, by anyone: Metal arithmetic tried under an audio session and a window of
drawn frames, which is this app's shape. Nothing found says that it works.**

`BGContinuedProcessingTask`, the one way Apple documents to the graphics processor in
the background, does not fit a key on a keyboard. Read here, in the SDK's
`BackgroundTasks.framework/Headers/BGTaskRequest.h`, of the resource `gpu`, iOS 26.0 and
later: "Task submissions will be rejected if the submitting app does not have the
correct entitlement. Background GPU execution is not supported on all devices." The
entitlement it names is `com.apple.developer.background-tasks.continued-processing.gpu`.
Fetched twice, that resource's page: "Not all devices support background GPU use." Only
read: the request's page, "The app submits this request from the foreground. Submission
needs to occur as a result of a person's action, such as tapping a button."; and Apple's
forum, threads 801229 and 797538, where an engineer of Apple's says it is for iPads with
an M3 or newer and no iPhone, and thread 816774, where a developer found it unsupported
on every iPhone tried.

### The processor instead: measured, and it is no way out

MLX has a processor device as well, and nothing above speaks against that. It was tried
on the Mac, from a copy of the sources outside the repository, with the engine's loading
and its decoding each wrapped in `Device.withDefaultDevice(.cpu)`. (`Device.setDefault`,
tried first, did not take: the line that names the device in use still said `gpu`.)

| Qwen3-ASR 1.7B at 8 bits, the 5.9 s sentence | to load | to recognise | processor time | peak footprint |
|---|---|---|---|---|
| graphics processor, as built | 0.4 s | 0.25 s | 0.5 s | 3.25 GB |
| processor | 41.5 s | 140.7 s | 182 s | 2.77 GB |

One run of the second row. 182 s of processor time in 183 s by the clock is one core of
fourteen. The text was the same to the character. **A phone's processor is slower than
this one, so MLX on the processor is no way for this model to take dictation on a
phone.** Not tried: a model that is not quantised, whose arithmetic may take another
path through MLX, and the smaller model below. Neither is on this Mac.

### Core ML: the processor is allowed; the Neural Engine, from iOS 27, by entitlement

Whisper runs through Core ML, which uses the processor, the graphics processor or the
Neural Engine as it is told for each part of the model.

- **The graphics processor**: as above. Our engine puts the feature extraction and the
  encoder there (`WhisperKitEngine.swift`, `ModelComputeOptions(audioEncoderCompute:
  .cpuAndGPU)`, which is section 24's choice), and WhisperKit's own default puts the
  feature extraction there (`melCompute: .cpuAndGPU`, read here in
  `Sources/WhisperKit/Core/Models.swift`). So neither as it stands may recognise off the
  screen. The change is to what Core ML is told, a few lines. Only read: WhisperKit's
  issue 194, where a contributor says in August 2024, "It's true that CoreML cannot run
  on GPU in the background", of an error reported in the feature extraction.
- **The processor**: Apple, `MLComputeUnits`
  (`developer.apple.com/documentation/coreml/mlcomputeunits`), fetched twice: "Use
  MLComputeUnits.cpuOnly to restrict the model to the CPU, if your app might run in the
  background or runs other GPU intensive tasks." Only read, the same contributor: "You
  can also limit it to just CPU, but since our models are optimized to ANE, the CPU
  accuracy may be degraded." On the Mac the processor wrote the same text, below.
- **The Neural Engine**: allowed in the background until iOS 27, by reports only. The
  same contributor: "I'd recommend using the ANE compute unit, which is allowed to
  submit work in the background." Apple's forum, thread 832048, a developer in June
  2026: "In iOS 26, Core ML reliably submits inference requests targeting the Neural
  Engine in the background. In iOS 27 Seed 1, this capability is currently broken."
  **iOS 27 changed it, and the user's phone is on 27.3.**

Fetched twice, the iOS and iPadOS 27 release notes
(`developer.apple.com/documentation/ios-ipados-release-notes/ios-ipados-27-release-notes`),
under Core AI, New Features, two items:

- "iOS 27 includes Neural Engine improvements for Apple Intelligence capable devices.
  The system now restricts background access to the Neural Engine, similar to GPU usage
  restrictions. Large model loading (over 1 GB) performance is improved on the Neural
  Engine. Neural Engine memory usage is now attributed to your app process instead of
  the system, and appears in the Allocations instrument. (174796039)"
- "Access to the Neural engine when your app is in the background requires the new
  entitlement: “com.apple.developer.background-tasks.continued-processing.inference”."

The first item opens with the devices that can run Apple Intelligence and does not say
whether the restriction is theirs alone. An iPhone 15 Pro Max is one of them by Apple's
lists, which were not read again for this.

And the entitlement's own page, Background Inference, a boolean, 27.0 and later, fetched
twice: "This entitlement works with BGContinuedProcessingTask, which lets your app’s
critical inference work finish on the Neural Engine even when your app moves to the
background before the task completes." "The system also requires the entitlement for any
Neural Engine access while your app is in the background, regardless of whether it’s
running a continued background task. You can perform inference with Core AI, Core ML, or
Metal Performance Shaders Graph."

Not found: whether a free personal team may have that entitlement; which devices it
works on; what becomes of a prediction that is refused, an error or the processor
instead; anyone who has run with it on a phone. **Asking for it would register a
capability with Apple, which is the user's to say.** Two reports do not fit and are not
explained. The third party's notes above have their own Neural Engine build of Qwen3-ASR
running for a minute and a half with the screen locked, on iOS 27.2.1 under "personal
signing", and name no entitlement for it. And an issue of a dictation app
(`github.com/getdictus/dictus-ios/issues/635`, only read) says that on an iPhone 15 Pro
Max "WhisperKit background transcription works on recent chips despite the mel model's
`.cpuAndGPU` default", which is from before iOS 27.

### Memory

Only read, all of it; the quotations marked *(copy)* were found in the saved copies.

- Apple gives no number for any iPhone, in front or not. "The memory limit that triggers
  the exception depends on the device, and once an app exceeds this limit, iOS
  terminates it."
  (`developer.apple.com/documentation/xcode/reducing-your-app-s-memory-use`.) Of
  `os_proc_available_memory`: "Memory limits can change during the app life cycle and
  don't necessarily correspond to the amount of physical memory available on the
  device." Of the entitlement that raises the limit,
  `com.apple.developer.kernel.increased-memory-limit`: "An increased memory limit is
  only available on some device models."
- Apple's kernel source (`bsd/kern/kern_memorystatus.c` in
  `github.com/apple-oss-distributions/xnu`): "Some devices give entitled apps a higher
  memory limit" and "Currently the default active and inactive limits are always the
  same." *(copy)* The figures themselves come from the device and are not published.
- Developers, by `os_proc_available_memory()`. On an iPhone 15 Pro Max on iOS 27.0 it
  "returns about 3.3 GB", and with the entitlement the app "gets about 6 GB"
  (`github.com/SideStore/SideStore/issues/1616`) *(copy)*. On an iPhone 16 Pro Max on
  27.2.1, under a free personal team in Xcode, 3.29 GiB and 5.99 GiB
  (`github.com/seedds/nxnative/issues/3506`) *(copy)*. Two more reports give 6 GB with
  the entitlement on phones of 8 GB.
- A free personal team: four reports from September to December 2026 say that a free
  team was given the increased limit, and one says its profile lacked it and the build
  for the device failed (`github.com/MrP42/local-voice-ai/issues/829`) *(copy)*.
  Extended virtual addressing, which is address space and not memory, Xcode refuses such
  a team in so many words: "do not support the Extended Virtual Addressing capability"
  *(copy)*. Apple's table of capabilities has no row for the increased limit; on its
  forum (thread 858620) an engineer of Apple's calls that table often out of date and
  says the way to know is to try.
- **Off the screen nobody has measured**, with audio, with a window or with neither.

Against that, Qwen3-ASR 1.7B measured 3.25 to 3.74 GB of footprint on the Mac for one
sentence, which is at or over the default reported for this phone. It no longer matters,
the model being ruled out another way. Whisper's models are far under it.

### Whisper for this phone

Read here, in WhisperKit's sources as pinned (`Models.swift`, the table it uses when its
makers' list cannot be fetched): for the chips "A16, A17 Pro, A18" and identifiers that
begin `iPhone16`, the default model is `openai_whisper-base` and fourteen are supported,
of which the best is `openai_whisper-large-v3-v20240930_626MB`, OpenAI's large-v3-turbo
compressed. **The full turbo that the Mac uses, 1.5 GB, is not among them.** The makers'
published list says the same, with A19 added *(copy)*, and the summary of their own run
on this model of phone says "Skipping model openai_whisper-large-v3-v20240930, disabled
for iPhone16,2." *(copy)*

Only read, the makers' data (`huggingface.co/argmaxinc/whisperkit-coreml` and their
benchmark sets):

| folder | size | their figures on an iPhone 15 Pro Max |
|---|---|---|
| `openai_whisper-base`, the default | 147 MB | |
| `openai_whisper-small` | 487 MB | |
| `openai_whisper-large-v3-v20240930_626MB`, which they recommend | 627 MB | 3.5 to 5.6 times as fast as the audio; peak 302 MB |
| `openai_whisper-large-v3-v20240930_turbo_632MB` | 646 MB | failed in their run of June 2025 |
| `openai_whisper-large-v3_947MB` | 948 MB | long recordings about half wrong, in both their runs |

Those figures are from June 2025: iOS 18.5, English, the app in front; the peak is the
agent's reading of their raw file. **No Chinese figure measured on any phone was found,
from anyone.** For Chinese the makers have 400 clips of Common Voice run on a Mac and
scored by the character, with the language given: 27.2 for the 626 MB model against 25.3
for the full turbo.

On the user's own 25 recordings, on this Mac: the 626 MB model 18.2% as recognised and
17.8% corrected, and `small` 28.3% and 27.1% (section 24); the Mac's built-in recogniser
22.1% and 21.5% (section 43). **Like with like, the 626 MB model is about four
characters in a hundred better than the built-in engine, and `small` is worse than it.**
The two sections were measured on different days, and the phone's own recogniser has not
been run on those recordings. Section 18 has two more things about these models from the
Mac: the 626 MB one took 211 s to load the first time, and the `_turbo_632MB` one
returned nothing when it was given a prompt.

In the app's size, measured here as objects compiled for a phone before any linking:
WhisperKit 2.0 MB and its core 1.6 MB; MLX 28.5 MB and 2.1 MB, with a bundle of shaders
of 5.2 MB. The app is 5.0 MB now.

### A smaller Qwen3-ASR

Only read; the three rows of figures were checked in the saved copy of the makers' page.

- It exists: `Qwen/Qwen3-ASR-0.6B`, Apache-2.0, released with the 1.7B. By its
  `config.json` it has an encoder of 18 layers 896 wide against 24 of 1024, and a
  language model 1024 wide against 2048, of 28 layers both: 0.94 thousand million
  parameters against 2.35.
- In MLX's form: `mlx-community/Qwen3-ASR-0.6B-4bit`, `-5bit`, `-6bit`, `-8bit` and
  `-bf16`, with 0.71, 0.78, 0.86, 1.01 and 1.56 GB of weights and the same set of files
  as the model this engine loads. The engine reads a model's dimensions from
  `config.json` and pins a download by size and SHA-256, so it should load one, given a
  manifest for it. **Not tried: none is on this Mac.**
- The makers' Mandarin figures, errors in a hundred by their own tests:

| | Whisper large-v3 | Qwen3-ASR 0.6B | Qwen3-ASR 1.7B |
|---|---|---|---|
| WenetSpeech, net | 9.86 | 5.97 | 4.97 |
| AISHELL-2 | 5.06 | 3.15 | 2.71 |
| Common Voice, zh-TW | 7.84 | 5.59 | 3.77 |

- Quantised, by a third party's card
  (`huggingface.co/felixfu824/Qwen3-ASR-0.6B-MLX-mixed-6-8bit`): on Common Voice zh-TW,
  5.85 unquantised against 11.22 for the 4-bit conversion. A Mandarin figure at 8 bits
  was not found; for English another third party found 8 bits the same as unquantised.
- On a phone, by the third party's notes above *(copy)*: the 8-bit 0.6B through MLX on a
  12 GB iPhone, in front, 1.29 GB at its peak and 234 ms a clip. On a phone of 8 GB: not
  found.
- Others have converted the 0.6B model for Core ML and the Neural Engine. That would be
  an engine written anew or a dependency, not a model `Qwen3ASREngine` can load, and off
  the screen it meets the Neural Engine's entitlement.

### Whether the engines compile for a phone

Measured here. From a copy of the worktree outside the repository, with no `iOS/` folder
and no `Local.xcconfig` in it: `xcodebuild -scheme WhisperKitEngine`, and again with
`-scheme Qwen3ASREngine`, each with `-configuration Release -destination
'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO`. Both `BUILD SUCCEEDED`, in 18 s and 40
s, **with no source changed**. One warning came from these sources, in
`WhisperKitEngine.swift`, and the Mac's build has it as well. Compiled, and no more:
nothing was linked into an app or run on a phone. Resolving the packages may have asked
GitHub about the versions already pinned, as every build that day did.

The products were looked through for the two private values before they were deleted:
none in 5,601 files, and none in the 2,789 of the command-line tool built for the Mac
from the same copy, also signed by nobody. The simulator build of the same day carried
the team in its simulated entitlements (`iOS/README.md`); these two, which sign nothing
and have no entitlements, did not. That is two builds, and the rule that no product is
shared stands as it was.

### On the Mac: time and memory

Measured here. Three invented sentences said by the fixture voice (`say -v Meijia`, 16
kHz), of 5.9, 14.4 and 20.3 s. `sayingtype transcribe --mode raw` with no personal
files, a process for each sentence, two runs of each after the model's file had been
read once. The time is what the command prints as `recognised in`; the memory is the
peak memory footprint that `/usr/bin/time -l` prints. Where two runs differed by more
than 0.03 s both are given.

| | 5.9 s | 14.4 s | 20.3 s | peak footprint |
|---|---|---|---|---|
| Qwen3-ASR 1.7B at 8 bits | 0.25 s | 0.53, 0.70 s | 0.76 s | 3.25 to 3.74 GB |
| Whisper large-v3-turbo, 1.5 GB, as built | 1.10 s | 1.39 s | 1.61 s | 0.41 GB |
| the same, Neural Engine only | 1.13 s | 1.42, 1.47 s | 1.65 s | 0.11 GB |
| the same, processor only | 1.47 s | 1.87 s | 2.14 s | 0.18 GB |
| Whisper small, as built | 1.13 s | 1.40 s | 1.67 s | 0.64 GB |
| the same, Neural Engine only | 0.59 s | 0.87 s | 1.12 s | 0.09 GB |
| the same, processor only | 1.15 s | 1.67 s | 2.05 s | 0.09 GB |

- Qwen3-ASR was run with the tool built from `main` on 2026-12-25. Whisper's rows are
  from a tool built from the copy, signed by nobody, with one switch added for what Core
  ML is told. "As built" is the feature extraction and the encoder on the graphics
  processor and the decoder on the Neural Engine; the other two tell Core ML the one
  thing for all three parts.
- **The text was the same to the character in all three ways, for both models and all
  three sentences.** That is three sentences in a synthetic voice.
- Processor only took 3.5 to 5.3 s of processor time a sentence, against about one
  second as built. It is quick by the clock because this Mac has ten fast cores, where
  the phone's chip is described as having two, which was not read again for this. **The
  Mac's processor-only figure is a floor for the phone, and no estimate of it.**
- The first load for the Neural Engine alone took 28 s for the turbo model and 15 s for
  `small`, once, while Core ML made each ready for it, and under half a second after
  that. Core ML keeps what it made in a cache of its own, which is on this Mac now.
- The Mac's footprint leaves out what the Neural Engine holds. The release note quoted
  above says that on iOS 27 it is counted against the app.
- Section 24 has 0.83 s as this model's median over the 25 recordings, inside one
  process. Why the first sentence of a process takes 1.1 s here was not looked into.

### How a model would reach the phone

Three ways, none of them tried.

- **Inside the app's bundle.** The phone downloads nothing and contacts nobody, and the
  app grows by the model.
- **Copied from the Mac into the app's container.** `xcrun devicectl device copy to`
  takes `--domain-type appDataContainer` or `appGroupDataContainer` with
  `--domain-identifier`, by its own help, read here. It needs the phone on a cable and
  an app installed for development.
- **Downloaded by the app**, as the Mac's is on first use: one connection from the phone
  to Hugging Face, which learns the phone's address and which model, and nothing that
  was said or typed. It is the only way for a person without this Mac, and the words
  about nothing leaving the phone would have to say it, as the Mac's say that a model
  already there is loaded without the network.

Storage: 627 MB for Whisper's 626 MB model, 1.01 GB for Qwen3-ASR 0.6B at 8 bits, 2.47
GB for the 1.7B, and whatever Core ML keeps ready for the Neural Engine beside it, whose
size was not found.

### The trial that would settle the rest, not done

**None of this has been asked of the user, and none of it is to be done without their
word.** It is written down so that what is asked is this and nothing wider. (It was
asked the next morning and made: section 60. What follows is as it was put to them.
Three things in it turned out otherwise: the tokenizer was verified, the app was 611 MB,
and it took a button and the app's own switch.)

- **What**: Whisper's 626 MB model through the engine already in the repository,
  recognising behind the window.
- **Downloaded, to the Mac, once**: the folder `openai_whisper-large-v3-v20240930_626MB`
  of `argmaxinc/whisperkit-coreml`, 627 MB. Hugging Face learns this Mac's address and
  which files, and nothing of the user's. Its tokenizer should be the one already on
  this Mac for the full turbo; that was not verified.
- **Installed**: what is in the repository with a trial screen and the Whisper engine
  added, built from a copy outside it, signed with the profiles already on the Mac and
  without `-allowProvisioningUpdates`, so that nothing new is registered with Apple and
  no entitlement is added. It has the same identifiers, so it takes the app's place on
  the phone as the trial builds of section 56 did, with the keyboard in it as it is, so
  that nothing the user set up on the phone has to be done again, and what is in the
  repository goes back afterwards. The model is inside the bundle, about 635 MB in all,
  and the phone contacts nobody.
- **Measured**, on the three invented sentences, which are in the bundle, with the
  microphone never opened. In front: the processor alone, then the Neural Engine: the
  time to load, the seconds a sentence takes, and whether the text is the Mac's. Then
  behind the window, with the user in another app: the processor alone, which is the
  question; then the Neural Engine with no entitlement, to see whether it is refused,
  moved to the processor or run, and the error's words; then one empty Metal command
  buffer, to see `notPermitted` with the window up. At each step
  `os_proc_available_memory()` and the footprint. The results are figures and error
  texts on the trial screen, for a photograph, and nothing is fetched from the phone.
- **The user's part**: the phone on its cable for the install; then standing by switched
  on, one button, the Home Screen for a few minutes, and a photograph of the screen.
- **Where it would be dropped**: the built-in engine typed 1.0 s and 0.5 s after the
  stop in section 56's fifth trial. If Whisper on the processor behind the window takes
  more than about 3 s for the 6 s sentence, it is not worth building.

**What both sessions would do first is not this.** The prize is about four characters in
a hundred, for an engine that is slower and that loses words across a pause (backlog
18e). A name that is misheard is the dictionary's work with any engine, and the phone
has no dictionary of the person's own yet (backlog P6). That is what the reviewing
session is putting to the user, who has not answered. (They answered the next day, the
dictionary first: section 59.)

### What is not known

As of that night. Section 60 has one run on the phone, which speaks to the first five
of these and to none of the rest.

- **Anything about a phone.** Every figure here is from the Mac or from somebody else's
  page.
- How long Whisper takes on the phone's processor alone, in front or behind the window,
  and whether it writes the same text there.
- Whether the Neural Engine is in fact refused behind a window with audio running on iOS
  27.3, what a refusal looks like, and whether a free personal team may have the
  entitlement.
- Whether Metal is refused behind this app's window. The documentation says so and
  states no exception; this app's shape has not been tried by anyone found.
- How much memory this phone gives the app, in front and off the screen.
- How the phone's own recogniser does on the 25 recordings. The built-in figure here
  is the Mac's recogniser.
- Qwen3-ASR 0.6B on the user's voice, and whether this engine loads it. It could only
  recognise with the app in front, which is the trip for each sentence that section 52
  has the user trying and not liking.
- MLX on the processor with weights that are not quantised.
- Most of what developers reported: read by an agent and not checked, except where
  marked.

The copy with the two trial switches is in this session's scratch folder and nowhere
else, and goes when that is cleared.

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

## 59. One's own dictionary on the phone: carried over the cable, and taught

Numbered past 58, which `main` holds: the mend of the fault in the dictionary that this
work found, described at the end of this section.

2026-12-27. After section 57 the user was asked which came first, their own dictionary
on the phone or the Whisper trial, and said 「先做字典，再往手機上試 Whisper」. Asked how the
dictionary should reach the phone, copied over the cable, taught in the app or imported
from the Files app, with that order recommended, they said 「好，照這個順序做，手機接上了」. Shown the
design for teaching, and asked whether the dictionary should stay in the phone's
backups, they said 「可以動工，字典留在備份裡」. This section is the first two of the three ways.
**The copy was made on the phone, and made again in two files. What was built for
teaching ran in a simulator, went onto the phone at 10:08 that morning, and the user
taught it a word there the same day: 「找到了，可以教，句子有改對」. That sentence is all that is known
of it on a phone.**

### The copy

Made by the reviewing session, and these are its facts as it gave them. `devicectl
device copy to --domain-type appDataContainer`, each of the Mac's two folders whole, to
`Library/Application Support/SayingType/dictionary` and `.../rules` in the app's own
container: three dictionary files and two rule files, as they are, the Mac's
`added-in-app.yaml` under its own name. The container had no `Library/Application
Support` at all before, and `devicectl` made the folders on the way. Both copies ended
with 0. Read back with `copy from` and compared with `cmp`: 3 of 3 and 2 of 2 identical,
and nothing else there. Before the copy, this branch's own `sayingtype correct` on the
Mac, which reads the same five files, left none out. The scripts printed counts and exit
codes, and the copies read back and every listing that named a file or the phone were
deleted. **Programs of both sessions read the files, and no word of what is in them
reached either session or any file that was kept; counts did.** The reviewing session's
counted their bytes and lines and compared them, and the builder's, later, loaded them
through the core and printed how many files and entries there were.

**The app's own container is the place, and not the folder it shares with the
keyboard.** Only `iOS/App/DictationModel.swift` uses `Pipeline` and `UserLocations`; the
keyboard holds no dictionary.

**Whether the app on the phone read them is not known.** The build that is on the phone,
section 56's, reads the two folders once, when it starts, and with its window up it can
stay in memory for hours; so the user was asked to swipe it away, open it and dictate.
They had not said how that went when this was written.

### What was built

In the worktree, on 2026-12-27. It went onto the phone that morning, which is at the end
of this section.

- **The files are looked at before every sentence, and when the app comes back to the
  screen**, and read again when they differ: `PersonalFilesStamp`, which is the core's
  and is what the Mac's controller asks, the names, sizes and dates of what the loaders
  would read. So a file put there over the cable is in force in the next sentence with
  no swiping away, and so is a word just taught. The stamp is kept whatever comes of the
  reading, so a fault is not met again before every sentence.
- **測試資訊 says how much is in force**: how many terms and rules, how many of the person's
  own files were read and how many were left out. That is how to see, by looking,
  whether files put there were read. The log has the same four numbers and no file's
  name: on a phone a name is the person's own word for what is in the file.
- **教它一個詞**, beside 複製 on the newest sentence, and from a long press on an earlier one,
  where a tap still copies. It opens a form with the sentence and the Mac's two fields,
  它寫成 and 應該是. **The wrong word is selected in the sentence with the system's handles
  and the first field fills itself**; the right one is typed. The sentence is a text
  view that cannot be edited, because SwiftUI's own text can be copied whole on a phone
  and not selected in part. An empty selection is not reported: the selection goes when
  another field takes the keyboard, and that is not the person taking back what they
  chose.
- **What it says before anything is kept** is the core's to decide and the same code as
  the Mac: `TaughtTerms.lesson` for what may be taught, and the sentence run again from
  what the engine wrote, once as things are and once with the lesson. That second part
  was private to the Mac's controller and is now `Pipeline.trial`, in the core, with
  tests; the Mac's controller was left as it is on this branch. The refusals have words
  of their own on a phone, because the Mac's send a person to a rule file and to the
  dictionary file, and a phone has neither to open.
- **A word still being chosen is not kept**, which the review asked for. A Zhuyin
  keyboard writes the sounds being typed into the field, as text, until a character is
  chosen for them; the form tries its fields at every change; and 加入字典 was alive at that
  moment, so a press would have kept a lesson whose right side was sound symbols,
  changing every sentence after it. While either field holds a Bopomofo letter or one of
  its tone marks there is no lesson, the button is off, and the line under the fields
  says 欄位裡還有注音符號，字選好之後才能加入。 The check is a value in the phone's library (`HalfTyped`),
  with tests, and is the form's and not the core's: `TaughtTerms.lesson` is as it was.
  The press also tries the fields again as they are at that moment, so nothing is kept
  that was not just looked at. **What it costs**: a word that is itself written with
  these letters cannot be taught on the phone.
- **The fields are tried a quarter of a second after the typing stops, and not at every
  key**, which came of a measurement, below, and was built after the review, at its
  word. What a try found is kept with the text it was found about and is shown only
  beside that text, so while a try is owed the line under the fields is the plain one,
  and never a verdict on words that are no longer there. 加入字典 is on whenever the two
  fields hold something to try that has not been refused, and **a press tries the fields
  for itself, as they are at the press**: nothing rests on the delayed try having run.
  The delayed try is the form's own task: begun again at every change of a field, and
  cancelled when the form goes. As the form appears the fields are tried at once.
- **加入字典** writes one line with `TaughtTerms.add`, the Mac's code, to
  `added-in-app.yaml` in the person's dictionary folder, which is the only file of
  theirs the app writes. The card then says 已加入字典 and shows the sentence as it is
  written now, with a button to copy that. What was already typed into another app is
  not touched, and cannot be.
- **教過的詞**, from the toolbar: what the taught file says, a word to a line, and a swipe
  that takes one out. A phone has no file to open and a wrong lesson changes every
  sentence after it, so teaching was not built without this.
- **Taking a lesson out is the first thing here that removes from a file of a
  person's**, and it is held to what adding does and no more (`TaughtTerms.remove`): the
  taught file and no other, only the word asked for, the file written whole from its
  entries as adding writes it, so that every other lesson's lines are byte for byte as
  they were. A lesson that is not there writes nothing; a taught file that cannot be
  read is left as it is. **One thing is lost that was not asked for**: a term taught for
  its capitals and then for a word is one entry with one alias, nothing in the file says
  the capitals were a lesson of their own, and taking the word out takes the entry, as
  `adding` already does when a word is taught again as something else. Keeping every
  such entry would leave a line behind each time an English term was taken out.
- The taught file's first lines, which are comments, now say the words were taught "in
  the app" where they said "in its history window", and that the file is written again
  when a word is taken out. A Mac's file gets the new lines the next time a word is
  taught there.

No permission is asked, nothing is registered with Apple, there is no network code, the
project file is not touched and neither is the keyboard.

**The dictionary stays in the phone's backups, by the user's word, and no mark is set on
the folder.** The mark that asks otherwise, `isExcludedFromBackup`, could not have
promised it: Apple's page "Optimizing your app's data for iCloud Backup", fetched twice
on 2026-12-27, says it "exists only to provide guidance to the system about which files
and directories it can exclude; it’s not a mechanism to guarantee those items never
appear in a backup or on a restored device." The same page says only that `/tmp` and
`/Library/Caches` are left out by default. Whether this phone backs up at all was not
looked at.

### Lessons carried from the Mac, and the phone's own

`added-in-app.yaml` is the file teaching writes, on either machine. After the first copy
the Mac's file of that name was on the phone, and a phone that teaches would have
written into it, and the next copy from the Mac would have written over what the phone
was taught.

**The layout, which is on the phone since the second copy**: the phone's
`added-in-app.yaml` holds only what the phone was taught, and the Mac's taught file goes
over as a file in `projects/` whose name sorts last there. `DictionaryLoader.files(in:)`
reads `global.yaml`, the other top files by name, `projects/` by name, then the taught
file; and an entry with `extends: true` only extends a term listed before it
(`TermDictionary.merge`). So last in `projects/` is the one place where the Mac's
lessons are read after every other file of the Mac's, as they are on the Mac, and before
the phone's, which then have the last word. `CarriedLessonsTests` holds this with
invented terms: the two layouts give the same entries in the same order; a name that
sorts too early gives a different dictionary; a word taught on the phone overrules a
carried lesson, and taking it back gives the carried lesson again with the carried file
untouched.

**That test would have passed on two empty folders.** Its first form took a temporary
folder's address from an object nothing held, the folder was gone before it was read,
and both sides were empty and equal. It counts the entries now.

It needed one copy made with care, before a build that teaches went on the phone: the
Mac's file of that name had to stop being the phone's, or the phone's list would open
with every lesson of the Mac's in it and taking one out there would do nothing, the
carried file still saying it. `devicectl device copy to --help` has
`--remove-existing-content`, "Whether to remove files from the destination directory on
the device. Only used when transferring directories. (default: false)", and the plan was
to set it for that one copy. **It does not do what its help says, and the plan would
have emptied the app's container**; what was found and what was done instead is under
"The copy made again", below.

**Shown on the Mac first, as the reviewing session asked, on the user's own files and
printing nothing of them.** A small program outside the repository links the core, loads
the Mac's own layout and the staged one with `DictionaryLoader.loadPersonal`, and prints
counts and yes or no. On 2026-12-27: three files in each, none left out, the same
entries in the same order, several hundred of them, and the same again with the shipped
dictionary under them; the staged copy was then deleted. On an invented pair staged
wrongly on purpose it said they differ. The user's folder has nothing in `projects/`
today, so the carried file is last there with nothing to sort against. It was run again
by the reviewing session for the copy, with the same result.

### What was run

- `./Scripts/test.sh`: every suite passes: the core's 421 tests in 49 suites, of which
  20 tests in three suites are new, and the phone library's 100 in 10, of which four in
  one are new. `./Scripts/lint.sh` finds nothing.
- **A simulator build signed by nobody, under the placeholder, has neither private value
  in it and runs.** `CODE_SIGNING_ALLOWED=NO APP_IDENTIFIER=dev.sayingtype.SayingType
  DEVELOPMENT_TEAM=` on `xcodebuild`'s command line, Debug, for a simulated iPhone 18
  Pro Max on iOS 27.3: no file anywhere in its derived data names the team or the
  identifier, where the simulator build of 2026-12-26 named the team 64 times
  (`iOS/README.md`). It installed and launched. It has no entitlements, so no folder
  shared with the keyboard, which 測試資訊 says.
- Thirteen photographs from that simulator, by launch arguments (`App/Demo.swift`),
  since nothing presses the glass of a simulator. The main screen with the two buttons.
  The form empty; with a lesson, saying 字典裡這個詞寫作「《奧德賽》」，會照這個寫 and 這一句會變成 with the
  sentence; with one character, refused. **The form with three characters selected in
  the sentence by `-SayingTypeDemoSelect`, the handles on them and 它寫成 filled with those
  three**, which is the selection reaching its field, by the same call a finger's
  selection ends in. The lesson kept: 已加入字典, the sentence as written now, the button to
  copy it. The list with that lesson, and empty after it was taken back, with the file
  then reading `"taught": []`. A launch after the lesson, where the same sentence is
  written with it. And the test facts three times: as launched; after a dictionary file
  was put in the simulator's folder while the app ran and the app was left and returned
  to, one more term and one more file; after a file that cannot be read was put there,
  the warning with its name on the screen and 1 個讀不進來. **Three more from a build made
  after the guard was added**: sound symbols in the second field, and in the first, each
  with the line that says so and the button off; and whole words in both, with the
  lesson and the button on as before.
- The simulator's log for those: `a personal file changed; reading them again`, `the
  pipeline has 51 terms and 13 rules; 2 personal files read, 1 left out`, `a word was
  taught`, `a taught word was taken back: yes`. No word and no file's name.
- The taught file the simulator wrote is readable by its owner alone, and is what the
  core's tests say it should be.
- An unsigned Release build for a phone compiles, 4,548 files with neither private
  value, and was deleted.

- **After the delayed try, a build with it, and seven more photographs.** Three
  characters selected in the sentence with the second field already filled: the form
  appeared with the first field empty, so the verdict on the screen, with the button on,
  can only have come from the try that waits. The two fields filled as the form appears,
  tried at once. Sound symbols in a field, one character, and one field alone, each with
  its line and the button off. **And the form's own button, run for the first time**, by
  a launch argument that presses it at the first change of a field
  (`-SayingTypeDemoPress keep`), which after a selection is while the try is still owed:
  there was no taught file before; after it the file was there, readable by its owner
  alone, with the one lesson, the form had closed and the card said 已加入字典. The same
  press with sound symbols in the second field kept nothing: the file read the same
  afterwards, and the form stayed and said why. That is the button's code run by an
  argument, not a finger on the button.

The words in every photograph and test are invented. The simulator used had not been
used before, and when the photographs were done the build was taken off it, it was shut
down and the build was deleted.

### The copy made again

Made by the reviewing session on 2026-12-27, before the build went on, and these are its
facts as it gave them.

**`--remove-existing-content true` empties the whole space the copy is made into, and
not the destination folder.** It was tried first where nothing could be lost, on test
files in the phone's temporary space (`--domain-type temporary`): with `root/a` and
`root/b` there, each a folder with files in it, and `other`, a folder at the top of the
space with one file in it, beside `root`, a copy into `root/a` with it set left only
`root` and `root/a` listed; `root/b` and `other` were gone. In the app's container it
would have taken the rules and the app's preferences with the old dictionary files. It
was not used, and it is not a thing to do to this container at all. Seen in the same
trial: a folder copied onto one that is there, with no removal, writes over a file of
the same name, a different length included, and leaves the others.

So nothing was removed, and the Mac's taught file of the old name was written over. The
staged folder was made by the script of this section, which gave the numbers it had
given before, and to it was added a taught file that holds no word, as
`TaughtTerms.render([])` writes one. The comparing program on that layout: four files,
none left out, the same entries as the Mac's own in the same order, and the same again
with the shipped dictionary under them. The staged folder was copied onto the app's
`dictionary` folder with no removal, which ended with 0, and read back: four files, each
the staged one byte for byte, nothing else there, and the two rule files still listed.
The staged copy, what was read back and the listings were deleted.

**On the phone since then**: the Mac's two hand-kept files, the Mac's taught words as
`projects/zz-taught-on-mac.yaml`, and a taught file of the phone's own with no word in
it. By the comparing program they give the dictionary the Mac has. Whether the app has
read them nobody has looked.

### The build on the phone

The user's word, to a message that named both the copy and the build: 「手機接上了，做好就裝」.
Built from `25bb44a`, the commit the reviewing session had just made, with nothing else
in the tree, which was the same before and after by a digest of it. `xcodebuild`,
Release, for `generic/platform=iOS`, with nothing set on the command line: begun at
10:07:43, ended with 0 by 10:08:28, no error, and no warning in this repository's files.
**Signed with the certificate and the two profiles already on the Mac, with no
`-allowProvisioningUpdates`, so Apple was asked nothing.** Both profiles were made on
2026-12-25 and end on 2027-01-01 at 09:52 UTC, which is when a build signed with them is
expected to stop opening: not seven days from the day it was made. The signature
verified. `devicectl device install app` to the one phone on the cable: begun at
10:08:46, ended with 0 at 10:08:49, over the build that was there, so the app's
container and the dictionary in it stayed. The product was deleted; the two logs are
kept with the private names taken out, and nothing of them is quoted here.

**The app was not opened from the Mac**, nothing was fetched from the phone and no log
of the phone's was read. In this build for the first time on a phone: teaching and the
list, the files read before every sentence, the counts in 測試資訊, and the icon.

### On the phone, by the user

The same day, as relayed by the reviewing session. They asked first 「「教它一個詞」在哪裏？」, and
were told that it is on a sentence's card, beside 複製, so there is none until a sentence
has been said, and that the book at the top is the list. Then: 「找到了，可以教，句子有改對」. **That
is all that was reported**: the button was found, a word was taught on the phone by the
person it is for, and a sentence came out right.

**Not said**: which keyboard the word was typed with, and whether typing in the form was
smooth; whether the wrong word was selected in the sentence or typed; whether it was the
card's line that showed the sentence right or a sentence said afterwards; anything of
教過的詞 or of taking a word back; what 測試資訊 counts; how the icon looks. Nothing was fetched
from the phone, so which word it was is not known here either, and should not be.

**A person who had just installed it could not find teaching**: the screen with no
sentence on it says nothing of it. The reviewing session has noted that for the user as
a line of words that could stand on the empty screen. It is not built, and is theirs to
ask for.

### Found on the way: a sound-alike match on the wrong characters

A demo sentence came out wrong, and it was the core and not the phone: on `main` since
the first commit, `鼠疫去奧德薩看了兩次` is written 《鼠疫《奧德賽》德薩看了兩次. `DictionaryResolver.resolve`
applies the exact matches and then the sound-alike ones, whose places were found in the
text as it was before the exact pass; each exact term before one that changed length
moves the edit by that much. Reported to the reviewing session, which reproduced it and
mended it on `main`, where it is section 58. It is not in this branch's change, and the
photographs use a sentence that does not meet it.

### What nobody has done

- **Most of it with a finger.** The user taught one word on the phone, so the form was
  opened and a lesson kept, by 加入字典 or by the keyboard's own key, which run the same
  code. Not reported, and so not known: the selection by hand, the long press on an
  earlier sentence, the swipe in the list, and whether the line under the fields can be
  seen with the keyboard up. **That a Zhuyin keyboard's half-typed sounds reach the
  field as Bopomofo letters is what the guard is built on, and nobody has said which
  keyboard they typed with.**
- **The rest of it on the phone.** The build is on it since 10:08:49 on 2026-12-27 and
  one word has been taught with it. Nothing is known there of the list, of taking a word
  back, of the icon, or of whether 測試資訊 counts the four files of the second copy.
- The files read again before a sentence said through the keyboard's key, with the app
  behind its window. The reading is the same call; that a file can be read there was not
  tried.
- How long keeping a lesson takes on a phone with a dictionary of several hundred terms.
  The pipeline is built again at the press. On the Mac that takes 56 ms with them,
  optimised.
- **A keyboard that composes in Latin letters, or in the parts of characters.** Pinyin's
  half-typed letters cannot be told from an English term, nor Cangjie's from a word, so
  the guard does nothing for them: a press of 加入字典 before the word is chosen keeps what
  is in the field, and the list is where it is taken back. Asking the field itself
  whether it holds text not yet chosen would cover every keyboard; SwiftUI's field does
  not say, and a field of UIKit's in its place was not built.
- **What a try costs on a phone.** A try runs the sentence twice and builds a resolver
  with the lesson in it, on the main thread. On the Mac (M4 Pro), the core optimised, at
  the middle of 200 tries: with a dictionary of several hundred terms under it, 13 ms
  for a sentence of 18 characters and 66 ms for one of 124; with the shipped dictionary
  alone, 7 ms and 57 ms. It grows with the sentence far more than with the dictionary.
  The form first tried at every change of a field, which on a phone, after a long
  dictation, would have been felt at every key; it tries a quarter of a second after the
  last change now, so typing does not wait for it. **What one try takes on a phone was
  not timed**, and the screen still stops for that long once the typing does. While a
  field holds sound symbols nothing is tried.
- A later copy from the Mac. It is to be staged the same way and made with no removal,
  and then it cannot touch the phone's own taught file, which the staged folder does not
  hold. Nobody has made one. A file taken away or renamed on the Mac stays on the phone:
  nothing here deletes one file there.
- The user's report of the first copy.

## 60. Whisper on the phone, behind the window: section 57's trial, made

2026-12-27, in the morning. Section 57 ended with a trial written out and not to be made
without the user's word. They gave it, as the reviewing session relayed it: 「進行下一步」,
and then 「可以，下載模型，做好就裝」, which that session took, for this trial and no
other, as their word for the download to the Mac and for a trial build on their phone,
with the repository's build put back afterwards. It ran on their iPhone 15 Pro Max that
morning. **Nothing in the repository's code was changed for it, and nothing here builds
Whisper into the phone.**

**What it found. With the app behind its window, Whisper's 626 MB model on the Neural
Engine recognised a sentence in 2.0 to 2.7 s, with no entitlement asked for, and wrote
what the Mac writes. On the processor alone it took 6.3 to 8.3 s, in front or behind,
and section 57 had said to drop that at more than about 3 s. One empty Metal command
buffer behind the window completed and was not refused. Making the model ready for the
Neural Engine took 90 s the first time, and the system kept 2 GB beside the model, which
nobody had foreseen.**

**Every figure from the phone below is one run, on three invented sentences in a
generated voice.** Nobody spoke, the microphone was never opened, and nothing was typed
with it.

### How it was measured, and what a figure here is worth

- **The phone.** An iPhone 15 Pro Max which, by the trial's own screen, has iOS 27.3,
  7.5 GB of memory and six cores, with low power mode off and its warmth 正常 when the
  run began and when it ended. It was on its cable, and charging by the pictures. One
  run, from 11:17:26 to 11:26:59.
- **The sentences.** Section 57's three, of 5.9, 14.4 and 20.3 s, said by the fixture
  voice (`say -v Meijia`, 16 kHz) and carried inside the app. Each begins with the words
  of the one before it and goes on longer.
- **How the figures reached this page.** As three pictures of the trial's screen, which
  the user sent to the reviewing session with 「試驗做完了，截圖在這裡」. The two sessions
  read them separately and read the same figures. Nothing was fetched from the phone.
  The third picture ends inside the last step.
- **A sentence's seconds** are the engine's own, from having the samples to having the
  text, which is what the app's log calls `recognised in`. Reading the file is outside
  them. **A load's seconds** are the engine's `prepare`.
- **Memory** is `os_proc_available_memory()` and the `phys_footprint` of `task_info`,
  read together when a step begins, after a load, and when the step ends, in MB of
  1,048,576 bytes.
- **Where the app was** is read when a step begins and when it ends: in front, or in
  the background with the window up and the phone not locked. A step that began or
  ended anywhere but where it was meant to is marked on the screen in red, and none
  was. **Where the app was between those two readings nothing recorded.** Before the
  first step behind the window the trial waited for four readings in a row, half a
  second apart, that the app was behind and the window up.
- **On the Mac and in a simulator**, where it says so: run by this session, on the M4
  Pro of section 57.

### The download

On 2026-12-27, finished at 10:29: the folder `openai_whisper-large-v3-v20240930_626MB`
of `argmaxinc/whisperkit-coreml`, with the repository at commit
`0f63a7800b00dd0226abd051b906c246e1907482`. Seventeen files, 626,718,238 bytes.

- **Nothing of the user's went with a request.** This Mac was looked over for a Hugging
  Face token by existence only, never read: none in the environment, and none of the
  files the makers' tools keep one in. The files were then fetched one at a time with
  `curl` under a plain client name, from the address that names the commit. Hugging Face
  learned this Mac's address and which files.
- Each file was held to the repository's own listing: nine by the SHA-256 the listing
  gives for a large file, eight by their git blob SHA-1. All seventeen matched.
- The folder as it arrived, by `find . -type f | LC_ALL=C sort | xargs shasum -a 256 |
  shasum -a 256` run inside it:
  `8dcf3e927b9bbda8a3f1fc6a3f71d9b2e94226e83abca751b6fc9fa1a2a20b7f`. The same digest
  was read from the model inside the signed app before it was installed.
- **The tokenizer is the full turbo's, and that is verified now**, where section 57 only
  supposed it. WhisperKit takes this model for a large-v3 by the size of its output and
  looks for `tokenizer.json`, `tokenizer_config.json` and `config.json` under
  `models/openai/whisper-large-v3` beside the model. Those three files were copied from
  this Mac's models folder, where the Mac's own Whisper had put them on its first use.
  **When they are missing, or do not load, WhisperKit downloads them, without a word.**
- It is kept in this session's scratch folder and was never in the worktree.

### The build that went on the phone

A copy of the worktree at `ca6c258`, outside the repository, with twelve files added or
changed: an executable for the Mac and six lines for it in `Package.swift`; a way to
tell `WhisperKitEngine` which of Core ML's units to use and never to download; the
trial's own two files in the app, and two lines in the main screen to show its panel;
the engine linked into the app target, which is four entries in the project file; and,
as data, the three recordings and the Mac's text for them. The keyboard was not touched:
it stayed 532 KB, with no symbol of WhisperKit's in it and nothing linked but what it
links in the repository.

- **Never the network.** The trial's engine refuses to load unless the model and the
  three tokenizer files are in the bundle, tells WhisperKit not to download, and points
  the makers' client at an address on the phone itself where nothing listens. The model
  is in the bundle: the app was 611 MB by `du` where the repository's is 5.8.
- **Never the microphone.** The recordings are read as files. The trial's files and the
  repository's engine target name no audio session, no audio engine and no speech
  recogniser. WhisperKit has functions that record; nothing here calls one.
- **What Core ML was told.** For the processor alone, `.cpuOnly` for the feature
  extraction, the encoder and the decoder. For the Neural Engine, `.cpuAndNeuralEngine`
  for all three, which leaves the graphics processor out. What the Mac's own engine
  does, the encoder on the graphics processor, was not asked of the phone at all.
- **A button and the app's own switch**, where section 57 had said one button. The
  window ends itself after five minutes with no sentence, and the part in front can take
  longer than that, so the trial does the front part first and then asks the person to
  switch 鍵盤待命 on and go to the Home Screen. It calls nothing of the window's. The
  screen says in words which part it is in, when it waits to be left, and when it is
  finished and may be photographed.
- **What it writes down.** Each step is written to a file in the app's cache folder
  before it begins, so that if the system ends the app the next opening says in which
  step. That did not happen. A step has a time limit, and the part behind the window
  240 s in all; nothing reached a limit.
- **Signed as the build of that morning**: the profiles already on the Mac, no
  `-allowProvisioningUpdates`, the same four entitlement keys and no new one, the same
  identifiers, so that it took the app's place and the container, the dictionary and the
  keyboard stayed. Installed at 11:15:10, in 16 s. The signed product was deleted from
  the Mac after the install.

The user's part: the button, wait for the screen to say the front part is done, the
switch, the Home Screen for as long as the screen said, back to the app, the pictures,
and the button that clears what the trial left.

### On the Mac and in a simulator first

Everything but the phone's own answers was run before the phone was asked.

**On the Mac**, the trial's executable, optimised, the model read from the same folder
layout as in the app, a process for each kind running the three sentences in turn. Two
runs of each are given where they differ, the second of them with the network denied:

| the 626 MB model, on the Mac | first load | later load | 5.9 s | 14.4 s | 20.3 s | peak footprint |
|---|---|---|---|---|---|---|
| processor alone | 7.6 s | 0.3 s | 2.4, 2.8 s | 3.0, 2.9 s | 3.5, 3.3 s | 210 MB |
| Neural Engine | 73.6 s | 0.8 s | 1.2, 1.1 s | 1.4 s | 1.6 s | 102 MB |

- The two kinds wrote the same text for the first and third sentences and differ in one
  character of the second, where one wrote 借 and the other 見. In the first sentence
  both wrote 見 where the voice says 借. These are the texts the phone's were held to,
  each kind to its own.
- **With the network denied the executable loaded and wrote all three sentences**, both
  kinds, under `sandbox-exec` with every network operation refused, and again with a
  refusal made to end the process. It was not ended, and the system's log had no
  refusal that named it.
- **The first version wrote nothing at all**, for every sentence. See `zh-TW` below.

**In a simulator** (iPhone 18 Pro Max, the app unsigned and built for debugging), the
whole run from the bundle, with a stand-in for the window, because a simulated iPhone
has no picture in picture. Every state of the screen was photographed. Its figures say
nothing of a phone and are not given as if they did: a simulator runs everything on the
Mac's processor, and it starved the app once it was behind, 115 s for the 5.9 s sentence
against 10 s in front. That is where Core ML's own copy was first seen, below.

### On the phone

Read from the three pictures. The steps are in the order they ran. The times of day are
when each step began.

| step | began | load | 5.9 s | 14.4 s | 20.3 s | available, MB | footprint, MB |
|---|---|---|---|---|---|---|---|
| in front: one empty Metal command buffer, `completed` | 11:17:26 | | | | | 3338, 3337 | 37, 38 |
| in front: the processor alone | 11:17:27 | 13.09 s | 6.28 s | 6.47 s | 7.40 s | 3337, 3287, 3201 | 38, 88, 174 |
| in front: the Neural Engine | 11:18:00 | 89.67 s | 1.89 s | 2.44 s | 2.85 s | 3200, 2715, 2259 | 175, 660, 1116 |
| behind: the processor alone, loaded in front | 11:26:09 | | 7.37 s | | | 3137, 3135 | 238, 240 |
| behind: the Neural Engine, loaded in front | 11:26:17 | | 2.27 s | | | 3135, 2255 | 240, 1120 |
| behind: one empty Metal command buffer, `completed` | 11:26:21 | | | | | 2255, 2255 | 1120, 1120 |
| behind: the processor alone, the same engine | 11:26:23 | | | 8.30 s | 7.97 s | 2255, 3132 | 1120, 243 |
| behind: the Neural Engine, the same engine | 11:26:41 | | | 2.67 s | 2.59 s | 3132, 2252 | 243, 1123 |
| behind: the Neural Engine, loaded there | 11:26:48 | 1.13 s | 1.99 s | | | 3267, 2649, 2333 | 108, 726, 1042 |
| behind: the processor alone, loaded there | 11:26:52 | 0.35 s | below the picture's edge | | | below the edge | |

- **Every sentence in the pictures was the Mac's text to the character**, thirteen of
  them. The last step's sentence is below the edge of the third picture; the step took
  6 s in all by its heading, 0.35 s of it the load.
- The front part ended at about 11:19:37. The trial then waited to be left until
  11:26:09, which was the user's time and no part of any figure.
- The app's cache folder, by the screen: 0 MB before, 2044 MB when the run was done,
  0 MB after the trial's own clearing.

**The processor alone is too slow, and being behind the window is not why.** 6.3 to
7.4 s in front, 7.4 to 8.3 s behind, where the built-in recogniser had typed 1.0 and
0.5 s after the stop in section 56. It is between two and two and a half times the
Mac's time for the same work, as section 57 expected of a chip with fewer fast cores.
Whisper on the processor is dropped, by the line section 57 drew before anything was
measured.

**The Neural Engine answered behind the window as it did in front**: 1.9 to 2.9 s in
front, 2.0 to 2.7 s behind, and in front about 1.7 times the Mac's. The release notes
quoted in section 57 say that from iOS 27 an app in the background is given the Neural
Engine only with an entitlement. This app has no such entitlement, was in the background
by its own reading at both ends of each step, and was not refused. **Nothing on the
phone names which unit did the work.** That it was the Neural Engine and not the
processor rests on two things: the sentences took a third of the processor's time, and
the footprint rose by 880 MB with the first of them, to the 1.1 GB it had reached in
front. What Core ML was told leaves the graphics processor out. Why it was allowed is
not known: a window that is playing, an audio session, a build for development, or a
rule that is not enforced on this version would each explain it, and nothing here tells
them apart.

**A load behind the window worked**, 1.13 s for the Neural Engine and 0.35 s for the
processor, both with what Core ML had made a few minutes before still on the disk and
the process still the same one. **The 90 s is the first load only.** A first load
behind the window was not tried, and neither was a load in a process just started.

### Memory

- **Available and footprint add to 3375 MB at every one of the twenty-one readings, in
  front and behind the window alike.** That is the most this phone gives this app, 3.30
  GB counted in 1,024s, which agrees with the 3.3 GB developers reported in section 57,
  and the first measurement here of the figure off the screen. It did not change when
  the app went behind.
- The processor alone: 50 MB for the load and 174 MB of footprint in all after three
  sentences.
- **The Neural Engine's memory is the app's on this phone**, as the release notes say:
  485 MB at the load and 1116 MB after three sentences, where the Mac's footprint for
  the same work was 102 MB.
- **And it comes and goes.** The footprint was 1116 MB when the front part ended and
  238 MB six and a half minutes later, with both engines still held; 1120 MB after the
  Neural Engine's next sentence; 243 MB sixteen seconds of the processor's work later;
  1123 MB after the Neural Engine again. About 880 MB that the system takes back when
  that engine is not being used and that returns with its next sentence. That next
  sentence took 2.27 s where the same one had taken 1.89 s in front, once.
- No memory warning reached the app.

Against the 3375 MB: Qwen3-ASR 1.7B has 2.47 GB of weights and measured 3.25 to 3.74 GB
at its peak on the Mac (section 57), so it does not fit without the entitlement for
more memory. The 0.6B at 8 bits has 1.01 GB of weights.

### One empty Metal command buffer

Behind the window, at 11:26:21, the app having been off the screen for a quarter of a
minute: a new command queue, one command buffer with nothing in it, committed and waited
for. Its status was `completed` and it had no error, the same as in front. Apple's page
says that a new command buffer from an app in the background is answered with an error;
this one was not. What that is worth for MLX is below, under what could follow.

### Core ML's own copy of the model

Nobody had foreseen it, and section 57 has it as a size that was not found. **When Core
ML first loads a model for a kind of unit it writes its own form of that model to the
disk**, in the cache folder of whichever program asked.

- In the simulator: `Library/Caches/` and the app's identifier, then
  `com.apple.e5rt.e5bundlecache`, a build number of the system, and two levels of
  hashes. For each of the trial's two kinds, an encoder of 2,426 MB and a decoder of
  384 MB: 5.5 GB after one run, for a model of 627 MB.
- On the Mac, the executable left the same folder in `~/Library/Caches/` under its own
  name: 6.9 GB after it had been run three ways. It was this session's and is deleted.
- **On the phone: 2044 MB after the run**, for the two kinds together, by the screen.
  Which part is the Neural Engine's the screen does not say.

The trial writes down which names are in the app's cache and temporary folders before it
begins, to four levels, and at its end removes every name that was not there, and its
button does the same after a run that was broken off. In the simulator that took 2,811
MB to none. On the phone the screen says 0 MB, and the user pressed the button
afterwards: 「已經按清掉了，手機還接著」.

**What a feature would have to keep on the phone is the model, 627 MB, and this copy
with it**: at most the 2 GB measured for the two kinds together, and how much of that
is the Neural Engine's was not measured. Without the copy every load is the first one,
90 s. The copy is in a cache folder, which the system may empty when the phone is
short of room, and under a name with the system's build number in it, so an update of
iOS probably means the 90 s again. Neither was seen happen.

### `zh-TW`

**Whisper writes nothing at all when it is told the language is `zh-TW`.** The
language is `zh`, and it wants the style sentence with it (`ContextEngine.styleExample`),
or it does not punctuate. This was known: the comment on `RecognitionContext.language`
says so, and every command that makes a context for Whisper says `zh`. The trial's first
version said `zh-TW` all the same, as the phone app does in the one place where it makes
a context without the context engine, when it has no pipeline:
`RecognitionContext(language: "zh-TW")`. The built-in recogniser, the only engine the
phone has, takes its language when it is made and does not read that one. Every
sentence came back as the engine having returned no text, for either model, with any
silence gate, with the network or without. It was found on the Mac, before the phone was
asked anything; found on the phone, it would have been the trial lost. **Anything that
puts Whisper on the phone must give it `zh`, and that line is one that does not.**

### The window, still up eleven minutes on

Seen, and probably no fault. The first picture was taken at 11:37 by the phone's clock
and shows the app in front with the window on the screen saying 待命中. The second and
third, at 11:38, show the switch 鍵盤待命 on and, at the left edge of the screen, the
grey tab with an arrow that the system leaves for a window pushed off the side. The
trial's first step behind the window began at 11:26:09, so the window was up by then.
When it went up the trial did not record: at some time after 11:19:37. The reviewing
session asked the user whether they had switched it off and on again in between, and
their words were 「打開一次之後就沒再動它」. By `StandingBy.longestIdle` the window ends
itself 300 s after the last sentence, or after it went up if there was none, and here it
had stood for eleven minutes at the least.

**The pictures themselves say that a sentence was dictated that morning.** The second
and third show the button 清除 at the top left, which the main screen draws only while
the app's list holds a sentence (`DictationScreen`, `if !model.sentences.isEmpty`). One
place adds to that list, after a recognition that wrote text; the list is kept in memory
alone; and installing the trial at 11:15:10 ended whatever process there was. So at
least one sentence was recorded and recognised on the phone between 11:15 and 11:38,
with the app's button or the keyboard's key. **When, the pictures do not say.** If one
ended after about 11:33, the window at 11:38 is the code doing what it says: the count
is from the last sentence, and a press that hears nothing begins it again as well.
This was first written here, and told to the user, as a window that stayed with no
sentence said. That was not known. Their words are about the switch.

**Asked, the user says they said nothing.** At 13:22 the same day the reviewing session
asked whether, between the trial and the pictures, they had spoken with SayingType, in
the app or with the keyboard's microphone key, and their words were 「沒有說過話」. By
those words nothing began the count again after the window went up, which was by
11:26:09, so the window should have been asked to go by about 11:31, and it was on the
screen at 11:37. That points back to a fault. **It does not settle it**: the button 清除
in the pictures still says that a sentence was recognised after 11:15, and when or how
nobody knows. The two have not been put together, and nothing was read or searched for a
cause on the strength of them.

The code was read for anything else that could keep the window, and nothing was found.
`sentenceInHand` is written in two places and is true only while the button is doing
something, which the first picture's button is not. The count is begun again in three
places, each of them a sentence ending or the window going up. The clock is on the main
run loop and is stopped only when the window comes down. The trial read whether the
window was up and wrote nothing of it. What reading cannot rule out is the system's:
that the window was asked to go and stayed, or that the system said twice that it had
gone up. **The ending has still never been seen on a phone**: section 54 saw it in a
simulator, on an iPad, with the app on the screen throughout. `Standby.end` now writes
a line when it first asks the window to go, where it wrote nothing and only the window's
going was logged, so that the log can tell a window never asked from one that was asked
and stayed. That line is in no build on the phone yet.

### Afterwards

The repository's build went back the same morning: `ca6c258` from the worktree, which
was clean and had the same tree before the build and after it, signed as before and
installed over the trial at 11:41:39 in 3 s, on the user's word that the phone was still
on its cable. Before it went, the product was looked through: no trial payload in it and
no string that names the trial or WhisperKit. It was then deleted. The copy with the
trial in it, the download and the pictures taken in the simulator are in this session's
scratch folder and nowhere else. The user's three pictures are where they sent them and
were not copied.

### What could follow: Whisper on the Neural Engine, built into the app

Not begun, and not to be without the user's word. Written so that what is asked is
plain.

**What it gives.** On the user's 25 recordings on the Mac, this model has about four
characters in a hundred fewer wrong than the Mac's built-in recogniser (18.2% against
22.1% as recognised, sections 24 and 43, measured on different days; run on one day in
section 61, as the engine stands, 19.2% against 22.1%, about three), and it writes
full stops, where the Mac's built-in recogniser writes none. A name that is misheard is
the dictionary's work with either engine.

**What it costs in use.** A sentence of 6 to 20 s was recognised in 2.0 to 2.7 s behind
the window, where the built-in recogniser took 0.34 s for 4.6 s of speech and 0.79 s for
9.2 s in section 56: about a second and a half more to wait after every sentence. Ninety
seconds once, with the app in front, before its first sentence, and probably again after
an update of iOS. Up to 2.7 GB on the phone. About 1.1 GB of the app's 3.3 while it
works. On the Mac, Whisper drops words and punctuation across a pause in a way
Qwen3-ASR does not (backlog 18e).

**What would be built**, none of it large by itself:

- The engine in the phone app: linked into the app target, told to use the Neural Engine
  for all three parts on a phone, told never to download by itself, and given `zh` with
  the style sentence.
- **A way for 627 MB to reach the phone**, which is the part with a decision in it. In
  the bundle, as the trial did: nothing to build, every install carries it, and the
  repository cannot hold it. Over the cable into the app's container, as the dictionary
  goes: the user's own Mac only. Or downloaded by the app from Hugging Face: the only
  way for anyone else, it needs a screen that shows it arriving, and the words about
  nothing leaving the phone would have to say it.
- The first load, shown: a minute and a half with the app in front, said on the screen,
  and the built-in recogniser used for any sentence before it is done.
- A choice of engine, in an app that has no settings yet, with the built-in recogniser
  the default and the fallback. The app records a sentence whole before it recognises
  it, so a sentence Whisper fails on or is refused can go to the built-in recogniser
  and is not lost.
- Silence. The engine's gate against Whisper's inventions over silence is measured for
  the Mac's model alone (section 24); for this one it would have to be measured, on the
  Mac.
- The room it takes, shown, and a way to take it off the phone.

**What is not known, and one of these could end it.** Whether the Neural Engine goes on
being given to this app behind its window: Apple's notes say it takes an entitlement,
the phone gave it once without, and an update could take it away with no notice. Asking
for the entitlement registers a capability with Apple, which is the user's to say, and
whether a free team may have it was not found. Then: the user's own voice through this
model on the phone, which nobody has heard; how the phone's recogniser does on the 25
recordings, the figure above being the Mac's; a load in a process just started; a phone
that is locked; warmth and battery over an evening; and what the app sees when the
Neural Engine is refused.

### What could follow: whether Qwen3-ASR can recognise behind the window

Not begun either. (The user chose this one the same day, its first part only: section
61. The 0.6B passed the line drawn for it.)

**What the empty buffer says.** That with this app's window up, a command buffer from
the app in the background was not answered with the error Apple's page describes.
**What it does not say** is more. The buffer had nothing in it, and whether Metal sends
such a buffer to the graphics processor at all was not found out; the refusals reported
in section 57 are of buffers with work in them, at the moment of running. It says
nothing of how quickly work would be done for an app that is not in front, nor for how
long. And MLX is more than Metal's permission: by those reports it ends the program
when a buffer fails, where the trial's buffer would have returned an error, and what it
holds for the graphics processor counts against the app's 3375 MB. (Corrected in
section 62: in the mlx-swift this is pinned to, a failed buffer is handed to a handler,
and the program is ended only when no handler is set. The engine sets none today.)

**The smallest trial that would settle it has a part on the Mac that may end it for
nothing.**

1. **On the Mac only, nothing on the phone.** `mlx-community/Qwen3-ASR-0.6B-8bit`, 1.01
   GB, downloaded as this model was, on the user's word: Hugging Face learns the Mac's
   address and which files. Then whether `Qwen3ASREngine` loads it at all, which section
   57 says it should and nobody has tried; its seconds, footprint and text on the three
   sentences; and, with the user's word for their recordings, the 25 through it with
   `bench`. **If it does no better on them than Whisper's 626 MB model and the Mac's
   built-in recogniser, there is nothing to try on a phone.** The 1.7B was no better on
   those recordings than Whisper's full turbo, 16.4% against 15.8% (section 25), and the
   makers' own figures have the 0.6B behind the 1.7B.
2. **On the phone, as this trial was**: the trial build in the app's place for a
   quarter of an hour, about 1.05 GB, a button, the switch, the Home Screen for a few
   minutes, pictures, and the repository's build back. In front and then behind the
   window, each step written down before it begins, because the answer may be the
   system ending the app: a command buffer with work in it, its result read back; MLX
   multiplying two matrices, checked; then the model, loaded, the three sentences, their
   seconds, text and memory.

- **Why the 0.6B.** The 1.7B does not fit in 3375 MB by the Mac's figures. Trying it
  means the entitlement for more memory, a capability registered with Apple, which is
  the user's to say; reports alone say a free team may have it.
- **What cannot be checked first.** MLX does not run in a simulator, so its steps would
  run for the first time on the phone. The rest of the trial's code is this trial's,
  which has run.
- **What it would not settle.** Whether a refusal comes only when something in front
  wants the graphics processor, or only after a time. What a feature must do when it is
  refused: if MLX ends the program, the recording has to be where the next start, or
  the built-in recogniser, can find it. And that Apple's page says the graphics
  processor is refused to an app in the background, so whatever ran would be running
  on no promise.

### What is not known

- **Whether any of it holds a second time.** One run, one phone, one version of iOS,
  charging, three sentences in a generated voice that begin alike.
- A person's voice through Whisper on a phone, the microphone, a dictation typed with
  it, and a sentence said while the Neural Engine's memory is away.
- Why the Neural Engine was given without the entitlement, and whether it will be next
  time.
- Whether a buffer with work in it runs behind the window. (It did, at 2 s, two
  minutes and four minutes after the app left the screen: section 62.)
- A first load behind the window, a load in a process just started, and what is left of
  Core ML's copy after an update of iOS or a phone short of room.
- How much of the 2044 MB is the Neural Engine's.
- The last step's sentence and memory, below the edge of the third picture.
- Where the app was in the middle of a step.
- A locked phone, low power mode, a warm phone, a phone doing something else in front
  that wants the processor or the Neural Engine, and the battery.
- A recording longer than Whisper's thirty seconds, on a phone.
- When the sentence was said that the pictures show, and so whether the window at
  11:37 is explained by it: the user says they said none in that time, and the button
  says one was recognised. And whether the window ends itself on a phone at all.
  (Section 62 saw it asked to go at 300 s and reported gone at 729 s, and says what
  that points to about this morning.)

## 61. A smaller Qwen3-ASR, on the Mac: whether it is worth a phone

2026-12-27, about noon. Section 60 ended with two things that could follow. The
reviewing session put them to the user, whose answer was 「Ｂ」: the Mac part of the
question whether Qwen3-ASR can recognise behind the window, and nothing on the phone.
That session's question had named the two things it needs: the download of the smaller
model to this Mac with no account information, as the Whisper folder was fetched, and
their 25 recordings run through it once, error rates and seconds only, no sentence
printed. So both had their word, for this and no more.

**What it found. `Qwen3ASREngine` loads the 0.6B as it stands. On the 25 recordings it
has 17.6% of characters wrong as recognised and 17.0% corrected, against 19.2% and
18.6% for Whisper's 626 MB model and 22.1% and 21.5% for the built-in recogniser, and
16.4% and 15.4% for the 1.7B, all four run the same day. It answers in 0.11 s. Its peak
footprint on the Mac is 1.8 to 2.8 GB, under the 3375 MB the phone gave the app; the
1.7B's is over that from the first sentence. By the line drawn before measuring, the
trial on the phone is worth asking for. Nothing here was on a phone, and nothing here
says the model can run there with the app off the screen.**

### The line, drawn before anything was measured

The reviewing session's, as it was sent: if the 0.6B does no better on the 25 than
Whisper's 626 MB model and the built-in recogniser, there is nothing to try on a phone,
and that is the answer.

### The download

Finished at 11:58:16: `mlx-community/Qwen3-ASR-0.6B-8bit`, public, not gated, tagged
Apache-2.0, with the repository at commit `89e96d92ba34aca20b3e29fb10cc284097d1219f`.
Eleven files, 1,010,773,761 bytes, of which `model.safetensors` is 1,006,229,426.

- Fetched as section 60's folder was: this Mac looked over for a token by existence
  only and none found, then `curl` under a plain client name, a file at a time, from the
  address that names the commit. Hugging Face learned this Mac's address and which
  files.
- Each file held to the repository's listing as it landed: one by the SHA-256 the
  listing gives, ten by their git blob SHA-1. All eleven matched.
- The folder, by the command of section 60:
  `b6e3268fbd2ffb6bb3858245dfda849b8045e94ec1724d13b291e79b0cc608b5`.
- The five files the engine asks for, as a manifest would name them:

| file | bytes | SHA-256 |
|---|---|---|
| `config.json` | 7,187 | `5d104a945fed08728ab010f12bf3ce5ab4d0794bba276d81bff5bd83ae9d2be0` |
| `tokenizer_config.json` | 12,487 | `4942d005604266809309cabc9f4e9cb89ce855d59b14681fdc0e1cc62ea26c4c` |
| `vocab.json` | 2,776,833 | `ca10d7e9fb3ed18575dd1e277a2579c16d108e32f27439684afa0e10b1440910` |
| `merges.txt` | 1,671,853 | `8831e4f1a044471340f7c0a83d7bd71306a5b867e95fd870f74d0c5308a904d5` |
| `model.safetensors` | 1,006,229,426 | `b5bfe4abc1b4c6e58b633096682ec2b6297298add1527119936107d211adf0e8` |

  The three tokenizer files are the 1.7B's, byte for byte.
- It is in a store in this session's scratch folder, laid out as the engine's own store
  is. **It was never in the person's models folder**, so nothing their app lists
  changed.

### Whether the engine loads it: yes, as it stands

Section 57 said it should and that nobody had tried.

- **No manifest is needed.** `Qwen3ASREngine.load` loads a model that is whole on disk
  and is not among the published ones without a word to the network, and says
  `unknownModel` only if that load fails. It is asked for as
  `--model qwen3-asr:Qwen3-ASR-0.6B-8bit`.
- Its `config.json` has the same 167 keys as the 1.7B's and differs in eight values, all
  of them sizes: an encoder of 18 layers 896 wide with 14 heads against 24 of 1,024 with
  16, and a language model 1,024 wide against 2,048, of 28 layers both, with heads of
  the same width. The model code reads each of those from the file or from the weights.
- **No source of the engine was changed.** One thing was, in a copy outside the
  repository, the worktree at `003de90` archived: six lines in
  `UserLocations.modelsDirectory`, so that an environment variable names another store,
  because no command takes one and the person's folder was not to be written to. The
  copy built for release in 51 s with no package fetched.
- The first load took 3.0 s, and 0.4 s once the file had been read.

**Every run below was made under `sandbox-exec` with every network operation denied**,
except the built-in recogniser's, which runs as the app. The Mac is section 57's M4 Pro.
Beside the 0.6B the store held a clone of the 1.7B from the person's models folder,
which was read and not changed and whose `model.safetensors` has the SHA-256 the
engine's manifest names, and a clone of section 60's Whisper folder with its tokenizer,
with section 60's digest.

### The three invented sentences

Section 57's three and its way: `sayingtype transcribe --mode raw` with no personal
files, a process for each sentence, twice each. The time is what the command prints as
`recognised in`, the memory is the peak footprint `/usr/bin/time -l` prints, in MB of
1,048,576 bytes. Both runs are given where they differ.

| | 5.9 s | 14.4 s | 20.3 s | peak footprint, MB |
|---|---|---|---|---|
| Qwen3-ASR 0.6B at 8 bits | 0.13 s | 0.37, 0.26 s | 0.37, 0.40 s | 2075, 1817; 2099, 2093; 2277, 2280 |
| Qwen3-ASR 1.7B at 8 bits | 0.24, 0.26 s | 0.54 s | 0.74, 0.77 s | 3341, 3368; 3650, 3654; 3805, 3836 |

- **The two wrote the same text to the character**, for all three sentences and both
  runs, and it is what the voice says. Whisper's 626 MB model wrote 見 for 借 in the
  first of them (section 60).
- The 1.7B's footprints are section 57's 3.25 to 3.74 GB, which were counted in 1,024s.

### The 25 recordings

`sayingtype bench` with no `--details`, the three engines one after another in one
process from the scratch store, begun at 12:03:38, 55 s in all; then
`./Scripts/as-app.sh bench --models apple-speech` at 12:04:59, which is a second copy
of the Mac app in command mode, the one built from `main` at `09d95f6` that morning. The
user's own copy of the app was running before and after, and was not touched. The
person's own dictionary and rules were read by both, as the app reads them, and no
vocabulary was sent to any engine.

| | as recognised | corrected | exact | median | slowest |
|---|---|---|---|---|---|
| Qwen3-ASR 0.6B at 8 bits | 17.6% | 17.0% | 6 of 25 | 0.11 s | 0.16 s |
| Qwen3-ASR 1.7B at 8 bits | 16.4% | 15.4% | 7 of 25 | 0.22 s | 0.33 s |
| Whisper 626 MB, as the Mac's engine runs it | 19.2% | 18.6% | 4 of 25 | 1.12 s | 1.62 s |
| the Mac's built-in recogniser | 22.1% | 21.5% | 4 of 25 | 0.15 s | 0.38 s |

- **No sentence of theirs was printed, quoted or kept**, said or expected. The command
  prints a line for each recording with its file's name, its seconds and a count; those
  lines were dropped before anything was written, and what was kept is the table.
  Nothing was written to the bench folder or copied out of it.
- **What a point is.** The recordings are 506 characters, 157 s of speech in all, one
  voice, the longest 10.6 s. A point is five characters. The 0.6B has 8 characters fewer
  wrong than Whisper's 626 MB model, 23 fewer than the built-in recogniser, and 6 to 8
  more than the 1.7B. **The 8 are small, on 25 sentences; the 23 are not.**
- Against earlier days: the 1.7B's and the built-in recogniser's error rates are
  section 43's to the decimal. Whisper's 626 MB model had 18.2% and 17.8% in section 24,
  measured there with its first-token threshold off; today it ran as the engine stands,
  with the gate the engine gives a model it has no measurement for. Whether that is the
  five characters was not looked into.
- **The built-in recogniser here is the Mac's.** The phone's own has never been run on
  these recordings.

So the line is passed, on both counts. The 0.6B is also ten times as quick as Whisper
on this Mac and twice as quick as the 1.7B.

### Memory, against the phone's 3375 MB

Peak footprint on the Mac, a process for each, twice each for the first two rows. The
last two are the 20.3 s sentence joined to itself three times and six times, because two
minutes is the longest recording the phone's key allows and the engine cuts a recording
at a minute.

| | 0.6B, MB | 1.7B, MB |
|---|---|---|
| the longest of the 25, 10.6 s | 1972, 1974 | 3408, 3525 |
| the 20.3 s sentence | 2277, 2280 | 3805, 3836 |
| one minute | 2751 | 4321 |
| two minutes | 2763 | 4328 |

- The long ones lost and repeated nothing with either model: 261 and 522 characters
  for 87 said once, in 1.2 and 2.3 s for the 0.6B.
- **The 0.6B's largest figure is about 600 MB under what the phone gave the app. The
  1.7B is at or over it from the first sentence**, as section 60 supposed.
- **These are a Mac's footprints.** What MLX holds on a phone, where the graphics
  processor's memory is the app's, was not measured, and the 0.6B's peak is twice the
  size of its weights and more, for a reason that was not looked into.

### What was written to this Mac, and taken away

Core ML wrote four entries, 2.5 GB, under `~/Library/Caches/sayingtype/` for the 626 MB
model during the bench, as section 60 would have it. The names in every such folder had
been listed before the run; those four were removed and no other, and the list is the
107 names it was. The scratch store, the copy and the table are in this session's
scratch folder and nowhere else.

### What this does and does not say about a phone

- **Worth trying is all it says.** Whether MLX is let run with the app behind its
  window is the whole of section 60's question and is untouched: Apple's page says the
  graphics processor is refused there, one empty buffer was not, and no buffer with work
  in it has been tried.
- The phone trial is section 60's second part as written there, with this model: a
  buffer with work in it, MLX multiplying, then the model on the three sentences, in
  front and behind the window, each step written down before it begins. **It is asked
  of the user again before anything is built for it.** MLX does not run in a simulator,
  so its steps would run first on the phone.
- For a phone the model would need what the Mac's has: Qwen3-ASR writes Simplified, and
  the phrase table that conversion leans on is in the phone app's bundle already
  (`SayingType_SayingTypeCore.bundle`, seen in an unsigned build), where the built-in
  recogniser has never needed it.

### What is not known

- **Anything about this model on a phone**: whether it runs off the screen at all, its
  seconds on the phone's graphics processor, its footprint there.
- A second voice. One person's 25 sentences are all any figure here rests on.
- How the 0.6B behaves where the 1.7B was studied and it was not: over silence, whose
  threshold was set on the 1.7B; over a hum before a sentence (section 40); across a
  pause (section 34); with vocabulary in its prompt; in the preview while speaking.
- The other conversions: 4, 5 and 6 bits are smaller and were not fetched. By a third
  party's card the 4-bit one is far worse on Mandarin (section 57).
- Why Whisper's 626 MB model is five characters worse than in section 24.
- Why the footprint is twice the weights, and whether it need be.

## 62. Qwen3-ASR's 0.6B on the phone, behind the window: section 61's second part, made

2026-12-27, afternoon. Section 61 ended with the 0.6B over the line drawn for it and a
trial on the phone worth asking for. The reviewing session asked, and the user's words
at 13:22 were 「可以，做手機上的第二步，沒有說過話」, and at 13:30 「手機還接著，裝好跟我說」.
That session read the consent as one trial build signed with what is on this Mac, one
install, one run, and the repository's build put back: no second trial, no entitlement
for memory or any other capability, no provisioning update, nothing of theirs copied on
or off the phone, nothing built into the app.

The first run was cut short by a fault of the trial's own, below. The reviewing session
asked the user for a second run of the build that was already on the phone, in a process
newly started, and they made it at 14:31. The phone's clock shows twelve hours, so 2:31
in its pictures is 14:31 here.

**What it found.** On this phone, behind the app's window, the graphics processor did
the 0.6B's work 2 s, two minutes and four minutes after the app left the screen. Each
time the trial's own buffer completed with the right answer and MLX multiplied right,
and the 5.9 s sentence took 0.49, 0.47 and 0.76 s and came out as the Mac writes it. The
app held 1767 MB at the most of the 3375 MB it is given, 1776 in the first run, and was
never left less than 2150 MB. No memory warning; the phone called itself 正常 throughout.
**Every part of the line is met**, in one whole run and the first third of another. It
is one phone, one version of iOS, work asked for over four minutes behind the window,
invented sentences in a generated voice, and Apple's page still says such work is
refused to an app in the background. Two things beside the question: the trial called a run that was
cut short finished, which cost the first run its last two rounds; and the window, asked
by its own code to go at 300 s, was reported gone at 729 s, a second after the app was
in front again. Which of two things that was is not shown yet.

### The line, drawn before anything was measured

The reviewing session's, as it was sent: it ends here if, behind the window, the
trial's own Metal buffer or MLX is refused at any of the three times, or the app is
ended in a step, or the 5.9 s sentence takes more than 3 s at any of the three times, or
less than 300 MB is left to the app after any sentence. Before the build went on the
phone it added that the 300 MB is to be held as well to the 3375 MB the phone gave the
app in section 60 less the highest the app held at any moment. Passing means a question
to the user and not a build.

### The build that went on the phone

A copy of the worktree at `9dec794`, outside the repository, with eight files added or
changed and a folder of data: an executable for the Mac and six lines for it in
`Package.swift`; one change in `Qwen3ASREngine`, which keeps the error of a model that
is on disk and will not load, where `try?` dropped it; the engine's half of the trial in
the engine's target, the same code on the Mac and on the phone; the trial's own two
files in the app and two lines in the main screen to show its panel; and the engine
linked into the app target with the folder as a resource, which is eleven lines of the
project file. The folder has the three recordings of section 60, the text this code
wrote for them on the Mac, and the model's five files. The keyboard was not touched:
542 KB, nothing linked but the system's, no MLX and no Qwen in it.

- **Never the network.** The model is in the bundle, 1,006,229,426 bytes, and the app
  was 1000 MB in 40 files. The 0.6B is not among the models the engine has fingerprints
  for, so it loads it from where it is told or not at all. The five files' SHA-256 read
  from inside the signed app are section 61's.
- **Never the microphone.** The recordings are read as files. The reviewing session
  held every file under the app, the keyboard, the phone's packages and the core to the
  repository's, byte for byte, but for the two lines in the main screen and the two new
  files, and those name no audio session, recorder or recogniser.
- **Steps, each written down before it begins**, to a file in the app's cache folder.
  On the screen: a Metal command buffer with work in it, MLX multiplying two matrices,
  the model loaded, the three sentences. Then the person switches 鍵盤待命 on with the
  app's own switch and goes to the Home Screen, and behind the window, as soon as the
  app has been seen there four times half a second apart: the buffer, the multiplying,
  the three sentences, no load. Again at about two and about four minutes after it left
  the screen: the buffer, the multiplying, the 5.9 s sentence. All of it is over before
  the window's 300 s. A step behind the window is not begun anywhere else, and one that
  began in one place and ended in another says so.
- **The buffer** is the trial's own kernel: a million numbers mixed on the graphics
  processor, the answers wiped before each run, read back and held to the same
  arithmetic done by the processor, with the buffer's status, its error's domain and
  code, and its own two clocks. **The multiplying** is two 512 by 512 matrices of small
  whole numbers, so that every order of adding gives the same answer, held number for
  number to three loops on the processor.
- **Once the buffer is refused behind the window, nothing more is asked of MLX there**,
  and the same after MLX itself is refused. The buffer is still tried at the later times.
- **Four ends told apart**: done; refused and caught, with MLX's words; ended by the
  program itself, with the signal; ended from outside with nothing said, which is the
  system, or a person sweeping the app away. See the next heading for the two things
  that made the second and third true.
- **Memory**: what the system says the app may still take, what it holds, and the
  highest it has held since it was opened, by the system's own ledger, after every
  step; and MLX's own count of what is in use, what it keeps and its peak, after the
  multiplying, the load and each sentence.
- **The window, watched and not touched.** `Standby.swift` is the repository's. The
  trial reads whether the window is up, and reads the lines the window's code writes to
  the log, from the process's own log, never while a step is in hand: up, asked to go,
  gone. It keeps when the app left the screen and returned and when the phone locked, as
  they happen, and how many sentences the app's list held at the start and at the end,
  the number only.
- **What it leaves.** It lists the names in the app's cache and temporary folders before
  the first run, says how much was written, and takes away every name that was not
  there, by itself when the run ends and again at the button. It looks at nothing
  outside those two folders.
- **The screen**, in Chinese: the button; wait for the front part to be said done;
  switch 鍵盤待命 on; the Home Screen, no microphone, no coming back, the screen moved
  now and then; back when the window has gone by itself or after seven minutes; the
  figures over the whole screen in two pages, a picture of each; the button that clears.
- **Signed as the builds before it**: the profiles already on the Mac, no
  `-allowProvisioningUpdates`, the same four entitlement keys in the app and the
  keyboard, the same identifiers, so that it took the app's place and the container,
  the dictionary and the keyboard stayed. Installed at 14:15:02, in 28 s. The signed
  product was deleted from the Mac after the install.

### What reading and rehearsing found before the phone was asked

**How MLX fails, in the version this is pinned to (mlx-swift 0.33.1), read in its
source.** A command buffer that fails stores `[METAL] Command buffer execution failed`
with Metal's words, and the thread that waits for the result throws it. MLX's C layer
catches that and hands the message to a handler. With no handler set, mlx-swift ends the
program with `fatalError`. `withError` sets one for the task, keeps the message and
throws a Swift error when its block ends. A task made inside inherits the handler; a
detached one does not, so it has to be set inside the work.

**This corrects sections 57 and 60**, which had it from developers' reports that MLX
ends the program when a buffer fails. It ends the program when nobody has set a handler.
That is how the apps in those reports were written, and how this repository's engine is
written today.

**`withError` does not stop the work.** The handler only keeps the message, and the
code goes on with whatever MLX handed back, which after an error at the making of an
array is no array at all. Tried on the Mac with an error that has nothing to do with a
graphics processor, two shapes that cannot be multiplied: the program evaluated the
result and ended with a bad access, exit 139, nothing printed. So the trial's own MLX
code asks after every call whether anything was reported. The engine's code cannot ask
without being changed, so its work runs in a task of its own under a handler that keeps
the message and never returns: the thread stops where the error was reported, the trial
is told at once, and the app lives on, one thread short. The same error, met by code
that asks nothing after its calls, came back as refused, with exit 0 and a product that
could be made afterwards. **A refusal by Metal itself was not rehearsed**: the only way
on this Mac is to disturb its graphics processor, and the user was working on it.

**A signal handler that only writes and returns is entered again without end.** The
trial tells a program that ended itself from one ended from outside by a line written
on the way out, from a handler for the signals a Swift `fatalError`, an `abort` and a
bad access raise. It was set to be handled once, with `SA_RESETHAND`, which is not
honoured for a trap or an illegal instruction. Rehearsed in a simulator, the program
never ended and wrote its line a million and a half times, 16.6 MB, in a few seconds.
On a phone that is a hung app filling its cache. The handler now gives the signal back
to the system first. Rehearsed again: one line of 12 bytes, the process gone, and the
next opening says 程式自己結束（訊號 5，Swift 的 fatalError）. **That rehearsal put the
system's dialog for a program that quit on the user's screen.** The end from outside
was rehearsed with a kill, which leaves no report.

### On the Mac and in a simulator first

**On the Mac**, the engine's half as an executable, optimised, the model read from the
payload's own folder, under `sandbox-exec` with the network denied:

| the 0.6B, on the Mac | multiplying | load | 5.9 s | 14.4 s | 20.3 s | 5.9 s again | MLX's peak | peak footprint |
|---|---|---|---|---|---|---|---|---|
| two runs | 0.007 s, then 0.002 s | 0.43, 0.42 s | 0.13, 0.11 s | 0.25 s | 0.36, 0.35 s | 0.11 s | 1953 MB | 2264, 2254 MB |

MLX held 959 MB after the load and after each sentence; its peak was 1222 MB at the
load, 1612 after the first sentence, 1850 after the second and 1953 after the third. A
run straight after a rebuild loaded in 2.75 s and took 0.42 s for its first sentence.
The texts are the same in every run, and converted they are section 61's to the
character; they are what the phone's were held to.

**In a simulator** (iPhone 18 Pro Max, the app unsigned and built for debugging, opened
with a sentence to show so that the system is asked nothing). MLX and its Metal library
build for a simulator and do not run there, so the multiplying, the load and the
sentences are stand-ins; the buffer is real. Every state of the screen was photographed,
with stand-ins for a buffer refused, MLX refused and caught, and each of the two ends.
The runner itself ran end to end with a pretended window and short waits: six steps on
the screen, the app sent behind another, the first round two seconds after it left, the
second and third at their times, back to the screen, finished; 11.4 MB written, Metal's
own cache, taken away by itself; the cache folder empty after the button. The reading of
the log was tried on the one line the window's code writes in a simulator. Its figures
say nothing of a phone.

### On the phone, the first of two runs

Read from two pictures the user took at 14:22 and gave to the reviewing session, which
read them first; the figures here were read again from the pictures where they are, and
the two readings agree. The times of day are the phone's. One run, three invented
sentences in a generated voice. iOS 27.3, low power mode off, the phone's own word for
its warmth 正常 at the start and at the end, no memory warning.

| step | began | answer | seconds | left to the app, held, highest held (MB) | MLX in use, kept, peak (MB) |
|---|---|---|---|---|---|
| on the screen: the buffer | 14:18:11 | `completed`, right | 0.4 ms by its own clocks | | |
| on the screen: MLX multiplying | 14:18:12 | right, on `Device(gpu, 0)` | 0.776 | 3288, 87, 87 | 0, 5, 5 |
| on the screen: the model loaded | 14:18:13 | | 4.16 | 2252, 1123, 1235 | 959, 3, 1029 |
| on the screen: 5.9 s | 14:18:18 | the Mac's text | 0.87 | 2187, 1188, 1411 | 960, 6, 1206 |
| on the screen: 14.4 s | 14:18:19 | the Mac's text | 1.15 | 2246, 1129, 1456 | 959, 18, 1260 |
| on the screen: 20.3 s | 14:18:21 | the Mac's text | 1.52 | 2176, 1199, 1763 | 961, 23, 1563 |
| behind, 2 s after leaving: the buffer | 14:20:52 | `completed`, right | 0.3 ms by its own clocks | | |
| behind: MLX multiplying | 14:20:52 | right | 0.009 | 2232, 1143, 1763 | 959, 29, 1563 |
| behind: 5.9 s | 14:20:52 | the Mac's text | 0.62 | 2185, 1190, 1763 | 962, 6, 1563 |
| behind: 14.4 s | 14:20:52 | the Mac's text | 1.30 | 2236, 1139, 1763 | 961, 10, 1563 |
| behind: 20.3 s | 14:20:54 | the Mac's text | 1.94 | 2225, 1150, 1776 | 961, 19, 1563 |
| behind, about 2 minutes: the buffer, MLX, 5.9 s | | **not done**: the app was on the screen | | | |
| behind, about 4 minutes: the buffer, MLX, 5.9 s | | **not done**: the app was on the screen | | | |

- The app left the screen at 14:20:50 and was back on it at 14:21:17, 27 s later. The
  first round ran from 14:20:52 to about 14:20:56. **So what this run says is that the
  graphics processor worked for this app in the first six seconds after it left the
  screen.** It says nothing of minutes later, and a short grace after leaving would look
  exactly like this.
- **The rounds at two and four minutes were not run, and that is the trial's fault and
  not the person's.** A round waits for its time and stops waiting when the app is on
  the screen again; each step then looks for three seconds for the app behind its
  window and is passed over; and the screen then said 試驗做完了，請拍兩張照. It should
  have said that two rounds were still to be done and asked the person to go back. The
  builder wrote it so and the reviewing session passed it. The user did what the screen
  told them. The window was by then pushed off the side of the screen, as the grey tab
  at the left of both pictures shows, so "wait until the window has gone" had no clear
  meaning either.
- The sentences took 0.62, 1.30 and 1.94 s behind the window against 0.87, 1.15 and
  1.52 s on the screen, where the first of them was the first sentence after the load.
  On the Mac the three took 0.11, 0.25 and 0.35 s.
- MLX's first multiplying took 0.776 s, most of it the making of its kernels, and the
  second 0.009 s.
- The trial wrote 20 MB to the app's cache and temporary folders, which held nothing
  before, and took it away by itself: nothing after.
- The events have the app off the screen for one second at 14:19:29, between the switch
  and the real leaving.

### On the phone, the second run

The same build, not installed again. The user swept the app away, opened it, pressed the
button that clears and then the one that begins, switched 鍵盤待命 on when the front
part was said done, went to the Home Screen eight seconds after the window was up, and
stayed away twelve minutes. Read from two pictures taken at 14:44, in the way of the
first run's, and the two readings agree. iOS 27.3, low power mode off, charging, 正常
at the start and at the end, no memory warning.

| step | began | answer | seconds | left to the app, held, highest held (MB) | MLX in use, kept, peak (MB) |
|---|---|---|---|---|---|
| on the screen: the buffer | 14:31:48 | `completed`, right | 0.4 ms by its own clocks | | |
| on the screen: MLX multiplying | 14:31:49 | right, on `Device(gpu, 0)` | 0.762 | 3292, 83, 83 | 0, 5, 5 |
| on the screen: the model loaded | 14:31:50 | | 4.15 | 2264, 1111, 1234 | 959, 3, 1029 |
| on the screen: 5.9 s | 14:31:55 | the Mac's text | 0.88 | 2173, 1203, 1406 | 961, 6, 1206 |
| on the screen: 14.4 s | 14:31:56 | the Mac's text | 1.15 | 2233, 1142, 1465 | 961, 16, 1260 |
| on the screen: 20.3 s | 14:31:58 | the Mac's text | 1.51 | 2158, 1217, 1762 | 965, 19, 1563 |
| behind, 2 s after leaving: the buffer | 14:32:12 | `completed`, right | 0.8 ms by its own clocks | | |
| behind, 2 s: MLX multiplying | 14:32:12 | right | 0.005 | 2248, 1127, 1762 | 959, 29, 1563 |
| behind, 2 s: 5.9 s | 14:32:12 | the Mac's text | 0.49 | 2161, 1214, 1762 | 960, 7, 1563 |
| behind, 2 s: 14.4 s | 14:32:12 | the Mac's text | 1.04 | 2182, 1193, 1762 | 961, 16, 1563 |
| behind, 2 s: 20.3 s | 14:32:13 | the Mac's text | 1.51 | 2150, 1225, 1767 | 966, 18, 1563 |
| behind, 121 s: the buffer | 14:34:11 | `completed`, right | 0.9 ms by its own clocks | | |
| behind, 121 s: MLX multiplying | 14:34:11 | right | 0.005 | 2262, 1113, 1767 | 959, 29, 1563 |
| behind, 121 s: 5.9 s | 14:34:11 | the Mac's text | 0.47 | 2170, 1206, 1767 | 962, 5, 1563 |
| behind, 240 s: the buffer | 14:36:10 | `completed`, right | 0.9 ms by its own clocks | | |
| behind, 240 s: MLX multiplying | 14:36:10 | right | 0.006 | 2275, 1100, 1767 | 959, 13, 1563 |
| behind, 240 s: 5.9 s | 14:36:10 | the Mac's text | 0.76 | 2189, 1187, 1767 | 960, 7, 1563 |

- The app left the screen at 14:32:10 and was not on it again until 14:44:11. The rounds
  began 2, 121 and 240 s after it left. The last was 248 s after the window went up, so
  all three were inside the window's own 300 s.
- The 5.9 s sentence took 0.49, 0.47 and 0.76 s behind the window, and 0.88 s on the
  screen as the first sentence after the load. Why the third round's was half as long
  again was not found out; nothing else that was recorded differs.
- The front part repeated the first run's: the load in 4.15 and 4.16 s, the sentences
  in 0.88, 1.15 and 1.51 s against 0.87, 1.15 and 1.52.
- The app's list held no sentence at the start and none at the end. 20 MB written,
  taken away by itself.

### The line, held to the two runs

| the line | first run | second run |
|---|---|---|
| the buffer or MLX refused behind the window, at any of the three times | not at the one time it was asked | not at any of the three |
| the app ended in a step | no | no |
| the 5.9 s sentence over 3 s behind the window | 0.62 s, once | 0.49, 0.47, 0.76 s |
| under 300 MB left to the app after a sentence | 2176 MB at the least | 2150 MB at the least |
| the same, as 3375 MB less the highest held | 1599 MB | 1608 MB |

The second run meets every part by itself. Passing means a question to the user and not
a build. The reviewing session put it, and their words were 「可以，先寫設計給我看，
已經按清掉了」. A design was written that afternoon, outside the repository. **Nothing
of it is built.**

### Memory

Before the model the phone would give the app 3288 and 3292 MB more and it held 87 and
83, which is section 60's 3375 MB both times. With the model loaded it held 1123 and
1111 MB, and between 1100 and 1225 after every later step. The least left to the app
after any sentence was 2176 MB in the first run and 2150 in the second. **The highest
it held at any moment was 1776 MB and 1767 MB**, by the system's own ledger, each
reached inside the 20.3 s sentence behind the window; 1763 and 1762 inside the same
sentence on the screen. That is 1599 and 1608 MB under the 3375. MLX's own peak was
1563 MB both times, against 1953 MB for the same three sentences on the Mac, where the
process held 2254 to 2274 MB at the most. **The phone held about 500 MB less than the
Mac for the same work**, which answers section 61's doubt in the phone's favour as far
as 20.3 s. Nothing longer was run on the phone.

### The window

**The first run did not see the window end itself.** The window's own code wrote one
line in that run's time: that it went up, at 14:18:28, and the trial saw it up at the
same second. The app left the screen at 14:20:50. At the run's end, 14:21:36, the window
was still up, as it should be 188 s after it went up. The app's list held no sentence
when that run began and five when it ended. The reviewing session has asked the user
about them; until their answer only the count is written.

**The second run saw the count run out.** The window's own lines: up at 14:32:02; asked
to go at 14:37:02, after 300 s with no sentence; gone at 14:44:12, 729 s after it went
up. The app was on the screen again at 14:44:11. The trial, which reads only what the
app believes (`isUp`), had the window up at 14:44:11 and gone at 14:44:14.

So the window was asked at 300 s, as the code says, and the app heard that it had gone
429 s later, one second after it was in front again. `Standby.end` asks again at every
tick until the system says the window has gone, so if the app was running all that time
it asked some 429 times. **What was on the glass in those seven minutes the app cannot
say**, and there are two readings:

- A. A stop asked for from behind is not carried out. The window stood there until the
  app was in front, where the next tick's asking was obeyed.
- B. The window went at 14:37, the app was suspended before it was told, and it heard at
  its return.

**Neither is shown, and until one is this is not called a fault.** (It is A: section 64,
the same evening.) The reviewing session has asked the user what they saw. If it is A, the main screen's sentence that
the window ends itself after five minutes is untrue in the one place it matters, behind
another app.

Read, without the phone, by a search made for this; the pages were read by a search
agent and what follows is its account of them, none of it tried here. The reviewing
session opened the four reports named below and they say what is said of them:

- Apple's page for `stopPictureInPicture()` says that it stops the window if one is
  active, and nothing about an app that is not in front.
- Developers on iOS 26.5 to 27.4 beta report a stop from the background ignored, with
  no callback and the controller still saying it is active: for a window fed sample
  buffers, as this one is (`github.com/streamyfin/streamyfin/pull/2723`,
  `github.com/homebase-id/chat-kmp/pull/1896`, whose author read the simulator's AVKit
  and found the stop acting only for a scene in front), and for one fed by a player
  (`github.com/NativePHP/mobile-media-player/pull/12`).
- Where a window did close behind another app, the callbacks came at once and the app
  was suspended a quarter of a second later
  (`github.com/superuser404notfound/AetherEngine/issues/1372`). That is against B's
  "suspended before it was told", from one report.
- Two ways are reported to close a window from behind: setting the controller's
  `contentSource` to nil, and letting the controller go.
- One of the same reports has a window that did close on a stop from behind, once, and
  does not explain it.

That is A's shape, on other people's phones.

**What the second run points to about the morning** (section 60). Once the count had
run out, the window went within a second of the app being in front, under either
reading. In section 60's pictures the window was up at 11:37 with the app in front, and
still at 11:38. A window whose count had run out would by this run have gone within a
second of that. So its count had probably not run out, which means it had begun again
after about 11:33, and that agrees with the button 清除 in those pictures, which says a
sentence was recognised after 11:15. The user's words, 「沒有說過話」, stay as they are.
The two are still not put together.

### Longer recordings on the Mac, and what else was read, for the design

On the Mac only, the same afternoon, the scratch tool with the network denied, a process
for each figure. The 20.3 s sentence joined to itself and cut to length, so invented
sentences in a generated voice. One line of the scratch copy's engine was changed to
take the longest piece from the environment and put back. Peak footprint of the process
/ MLX's own peak, MB:

| recording | pieces of at most 60 s, as shipped | at most 30 s | at most 20 s |
|---|---|---|---|
| 20.3 s | 2274 / 1953 | | |
| 30 s | 2327 / 2148 | | |
| 45 s | 2526 / 2341 | 2244 / 2065 | |
| 59.5 s | 2756 / 2617 | 2281 / 2118 | |
| 120 s | 2751 / 2596 | 2330 / 2145 | 2224 / 1899 |

- **The peak follows the longest piece and not the recording**: two minutes in pieces
  of 30 s peaks where one 30 s sentence does.
- Two minutes, six sayings begun in every cut, none lost and none repeated. Pieces of
  60 and of 30 wrote the same words and differ in commas and full stops, 25 full stops
  and 24. Pieces of 20 wrote one word wrong.
- Seconds: 0.35, 0.53, 0.84, 1.15 and 2.3. The phone took 4.3 to 5.5 times the Mac's at
  20.3 s. **Nothing past 20.3 s was run on the phone.**

Read in mlx-swift 0.33.1 beyond what is above: `eval` schedules the work under its lock
and waits for it outside the lock, drops the result code and returns; `checkedEval` is
`withError` around `eval`; the handler for the whole program is called inside the
handler's own lock, so one that never returns holds it. The engine makes MLX compute in
three places and nowhere else: the question of language, and two lines of the loop that
writes a token.

An unsigned build of the trial's copy for a phone, made to read sizes and deleted: the
app's program is 29,317,008 bytes with the engine linked, against 4,010,832 in the
repository's build, and MLX's bundle with its Metal library is 5,488,512. About 31 MB,
a little of it the trial's own code. The keyboard is the same size in both.

### Afterwards

- **The repository's build is back on the phone**, installed from 14:48:56 to 14:48:58.
  From a clean tree at `cb49daa`, whose app code is `9dec794`'s: the difference between
  the two over `iOS`, `Sources` and `Package.swift` is empty. Release, the profiles on
  the Mac, no provisioning update, the same four entitlement keys in the app and the
  keyboard. 5909 KB in 29 files; no trial name, no MLX and no Qwen in the app or the
  keyboard; the keyboard 542,112 bytes.
- **What the trial left on the phone**: the user pressed the button that clears after
  each run. Before the install the app's cache folder was listed from the Mac, the count
  only: seven entries, none of them the trial's. Nothing else was read from the phone,
  and nothing was fetched from it at any time.
- **Deleted from the Mac**: both signed products with their build folders, the copy of
  the signing settings in the trial's copy, and the build made for sizes.
- **Kept in the session's scratch folder** until the reviewing session says otherwise:
  the trial's copy, 2118 lines added in eight files, with its payload; the 0.6B's store;
  the logs and the simulator's unsigned products; the design.
- On this Mac one thing happened that was not meant: the dialog above. Both simulators
  that were started are shut down with the app taken out.

### What is not known

- **A third run, another phone, another version of iOS.** Twelve minutes of one
  afternoon, the phone charging in the second run's pictures.
- **A refusal.** Every buffer completed, so what MLX, the engine and an app do after
  one on a phone has never been seen; it was rehearsed only with an error that has
  nothing to do with a graphics processor.
- Longer than four minutes behind the window; a locked phone; low power mode; a warm
  phone; something in front that wants the graphics processor.
- A recording longer than 20.3 s on the phone, its memory and its seconds. A load
  behind the window, and a second load.
- The user's own voice through the 0.6B on a phone, the microphone, and a sentence
  typed with it.
- Whether the system ends an app that holds 1.1 GB behind its window sooner than one
  that holds 90 MB.
- Heat and the battery over hours.
- Why the third round's sentence took 0.76 s.
- What was on the glass between 14:37:02 and 14:44:12.
- The five sentences in the app's list at the end of the first run.
- And Apple's page says the graphics processor is refused to an app in the background.
  Whatever ran here ran on no promise.

## 63. Whether the 0.6B hears this person better than the phone's own recogniser: measured on the phone

2026-12-27, afternoon. Section 62 showed that the 0.6B can do its work on this phone
behind the window. It did not show that it is worth having there: the only figures that
set it beside the built-in recogniser were the Mac's (section 61: 17.6% and 17.0%
against 22.1% and 21.5%), and the phone's recogniser is not the Mac's, nor is it asked
in the same way, since the phone app gives it the dictionary's terms as hints. A design
for the 0.6B in the phone app had been written, outside the repository, and the
reviewing session made this measurement its step 0, before anything of it is built. The
user's words were 「可以，做測量版，做好就裝」. What that session read them as: a
measurement build with their 25 bench recordings and the texts read for them inside it,
one install once reviewed, one run, and the repository's build back. Nothing else of
theirs copied, no entitlement, nothing registered, nothing in the repository, nothing of
the design begun.

**What it found.** On the phone, corrected, the 0.6B had 86 characters wrong of 506 and
the built-in recogniser as the app asks it today had 109: 23 fewer, and it answered all
25. **That is over the line drawn beforehand**, which was 15. As recognised it was 89
against 112. The 0.6B has as many wrong as on the Mac in every one of the recordings,
and the phone's built-in recogniser has the Mac's totals.
The hints the app gives the built-in recogniser changed no count in any recording. The
0.6B took 0.46 s for a sentence where the built-in one took 0.18 s. A recording of 30 s
in one piece took it 2.26 s and one of a minute 5.02 s, both with the Mac's text, and
the minute left the app 1065 MB at its lowest where the half minute left 1631. Which of
the two recognisers is better on these recordings is fairly firm; by how much is not:
it is 25 read sentences in one voice, and resampling them puts the 23 anywhere from 4
to 43. Passing the line is a question to the user, not a build.

### The line, drawn before anything was measured

The reviewing session's, as it was sent: corrected, the 0.6B has at least 15 characters
fewer wrong than the built-in recogniser as the app uses it today, and answered all 25.
Under that the design is not built, and that is the answer. Over it is a question to the
user, as before.

### What was measured

All of it with the app on the screen: no window, no microphone, no network.

1. The 25 recordings, each recogniser given the same samples, after one warm-up that is
   not counted, as `bench` does:
   - the built-in recogniser as the app asks it today, with the terms `ContextEngine`
     chooses from the dictionary the app has loaded, by the app's own two lines, and
     the recording given whole, as the app gives it once the person has let go;
   - the built-in recogniser with no hints, to stand beside the Mac's 22.1% and 21.5%;
   - the 0.6B, language given, no vocabulary.

   Scored with the core's `CharacterErrorRate` as `bench` scores: as recognised, after
   script conversion only, and corrected, through the pipeline the app loads on that
   phone, by `DictationModel.loadPipeline`'s own call. An answer that is an error is
   every character wrong. The built-in rounds went first, so that their figures were on
   disk before MLX was asked for anything.
2. Only when those figures were written: the invented recordings of 30.0 s and 59.5 s
   from section 62, through the 0.6B in one piece each, with seconds, whether the text
   is the Mac's, the least the system would still give the app while it ran, read twenty
   times a second, and what the app held after. That was to settle whether a long
   dictation is cut into pieces of 30 s or of 60 on the phone.

### The recordings and the words

They are one person's voice and what they read. The rule the reviewing session set: no
sentence, said, expected or recognised, on the screen, in the record, in a log, in a
test, in a picture or in a message; recognised text is scored in memory and dropped; the
record holds numbers.

How the code held to it. `BenchMeasure`, in the engine's target, is the one place the
sentences were: a sample's text is not public, so the app that holds the samples cannot
read it; what a recogniser writes lives inside `score` and is gone when it returns; what
comes back is seconds, two counts of wrong characters, the length, and whether there was
an answer, with the kind of error when there was none and never the error's own words.
The record on the phone was those numbers and the code's own words. No count of the
person's dictionary was in it either: only whether hints were given, whether their own
dictionary was there and whether one of their files was left out, each as yes or no. The
recordings were copied into the scratch copy's payload by a script that prints counts
and exit codes, into a folder the copy's git ignores, for the one signed build, and
taken out straight after the install.

### On the Mac first

The same scorer, from a small tool, over the 25 recordings where they are, with the
pipeline `bench` loads and the network denied:

| | section 61, `bench` | the scorer |
|---|---|---|
| as recognised | 17.6% | 89 of 506, 17.6% |
| corrected | 17.0% | 86 of 506, 17.0% |

Exact 6 of 25, none unanswered, median 0.11 s, slowest 0.17 s. Three recordings hold 37
of the 86. Run three times as the scorer changed, the same each time.

### In a simulator, with stand-ins

MLX does not run in a simulator and a simulator has no recogniser, so every recogniser
was a stand-in that writes an invented sentence with its end left off, and the 25
recordings were the trial's three invented ones in turn. The microphone was revoked and
the app launched only with a sentence given. Photographed: a whole run; the model
refusing at its tenth recording; the model silent from its tenth, which waits a minute
and asks no more; the built-in stand-in giving nothing for two of its 25, one as nothing
heard and one as an error; stopped by the person; the notice to come back; the app ended
from outside in the first part and in the second, then opened again with what was done
still on the page. The page of figures fits one photograph on the largest and the
smallest phone there is here. A release build for a phone, unsigned and with no
recordings in it, compiled the code a simulator leaves out and has none of the
simulator's launch arguments in it.

**What no rehearsal reached.** The built-in recogniser's two rounds: a simulator has no
recogniser, and a bare tool on the Mac is killed for asking the system for one. They ran
for the first time on the phone.

### What went wrong on the way

- **The first run in the simulator ended itself.** One statement read the record and
  wrote it at once (`record?.leastAvailable = min(record?.leastAvailable ?? .max, …)`),
  which Swift catches at run time under `@Observable` and ends the program for. It
  compiled. It would have ended the app on the phone at the first recording. It left a
  crash report on the Mac and may have put the system's dialog on the user's screen,
  the second time this session has done that; the reviewing session was told at once.
  Since then a simulator run of the scratch copy that meets a signal ends itself
  quietly, with no report, and a phone's is as it was.
- **The record said the recording last done and not the one in hand**, so a record the
  app was ended in would have named the wrong place. Found by ending the simulator's
  run from outside and reading what it left.
- **The reviewing session sent the build back once**, for the part no rehearsal could
  reach. As first written, a recording the built-in recogniser gave nothing for was
  only counted, so that if some had come back empty the page could not have said why,
  and there was to be one run. Three things were added: why a recording was not
  answered, as a kind (nothing heard, or a case, or a domain and a code), listed with
  counts under its round; the verdict line saying when the built-in recogniser left any
  unanswered, since a margin made of its failures is not a margin of hearing; and
  whether the person's own dictionary was there, because the shipped files alone also
  load and also give hints. None of the three was needed in the event: every recording
  was answered and their dictionary was there. They are what made that knowable.

### The build that went on the phone

The trial's copy of section 62, outside the repository, with the measurement added: 10
files changed against the trial as it had gone on the phone, three of them new, some
1,400 lines added, read whole by the reviewing session, and the three additions read
again.
Staged at 15:57:19: 25 recordings and 25 texts, none seen by the copy's git. Signed as
the builds before it, Release, nothing overridden, no provisioning update. Verified
before it went: the signature; the same four entitlement keys on the app and the
keyboard as every build; 25 and 25 in the product, byte for byte the person's own; the
model's five files identical to the checked store's; none of the simulator's launch
names in the program; the keyboard 542,432 bytes with nothing of MLX or the measurement
in it. 1.0 GB in 92 files, nearly all of it the model. Installed once, 15:58:36 to
15:59:04.

Straight after: the recordings out of the copy's payload (50 files, none left), the
signed product and its derived data deleted (2,390 files, 50 of them the recordings),
the copy's signing configuration deleted, and no folder named for the recordings left
under the scratch folder, Xcode's derived data, the temporary folder or the user's
caches. The person's own folder was read and not changed.

### On the phone

One run, 16:03:11 to 16:03:50, from the user's one photograph of the page. iOS 27.3,
7.5 GB of memory, low power off, the phone calling itself 正常 at both ends, no memory
warning. All five parts whole, nothing asked a second time. 25 recordings, 157 s,
506 characters. The dictionary and rules read, the person's own dictionary there, hints
given.

| | as recognised | corrected | exact | unanswered | median | slowest |
|---|---|---|---|---|---|---|
| built-in, with the app's hints | 112, 22.1% | 109, 21.5% | 4 | 0 | 0.18 s | 0.42 s |
| built-in, no hints | 112, 22.1% | 109, 21.5% | 4 | 0 | 0.18 s | 0.40 s |
| 0.6B | 89, 17.6% | 86, 17.0% | 6 | 0 | 0.46 s | 0.82 s |

The built-in recogniser was ready in 0.00 s. The 0.6B loaded in 5.19 s; after loading
the system would still give the app 2258 MB, the app held 1118 and had held 1230 at the
most, and MLX counted 959 MB in use.

**The line.** 109 less 86 is 23, and all 25 were answered: over it.

The long recordings, each in one piece:

| | seconds | text | least the system would give while it ran | highest the app had held | after: would give, held |
|---|---|---|---|---|---|
| 30.0 s | 2.26 | the Mac's, to the character | 1631 MB | 1853 MB | 2166, 1210 |
| 59.5 s | 5.02 | the Mac's, to the character | 1065 MB | 2343 MB | 2198, 1178 |

MLX's own peak was 1691 MB after the first and 2141 after the second. After any of the
25 recordings the least the system would give was 2136 MB. The app's cache folders held
nothing before, 20 MB when the run was done, and nothing once swept; after the user
pressed the button that clears, the app's cache folder on the phone was listed from the
Mac as counts: seven entries, none of the measurement's.

### What to make of it

- **By recording, the 0.6B was better in 12, worse in 4 and the same in 9.** The three
  largest gains hold 14 of the 23, and its worst loss is 4 characters in one recording.
  The 23 has a standard error of about 10. Resampling the 25 recordings gives 4 to 43
  at 95%, under 15 one time in five, and none or worse about once in a hundred. So
  that the 0.6B hears these recordings better is fairly firm, and by how much is not.
- **What was measured on the Mac held on the phone, for these two.** The 0.6B's count
  is the Mac's in every one of the 25. The phone's built-in recogniser came to the
  Mac's totals of section 61: 22.1%, 21.5%, 4 exact. A next comparison of these two can
  begin on the Mac, without the user's phone.
- **The hints changed nothing**: the built-in recogniser's count is the same in every
  recording with the app's terms and without them. Section 43 found the same on the
  Mac with thirty terms. It is recorded and nothing is changed for it: the correction
  after recognition is the part that does the work, three characters here.
- **Pieces of 30 s stand** for the design. Two of them cost 4.5 s and leave 1631 MB;
  one of 60 costs 5.0 s and leaves 1065, of the 3375 MB the phone gives the app. So the
  shorter pieces are the quicker as well as the lighter, and what they cost is one more
  join, which the model closes with a full stop (backlog 18f). (Of a whole minute it is two
  joins: the cut is looked for before the limit, so 59.5 s is three pieces; section 65.) The design had estimated
  2.3 to 2.9 s and 5 to 6.4 s from the Mac's figures; the phone was at the quick end of
  both.
- The 0.6B is two and a half times slower than the built-in recogniser on a sentence,
  0.46 s against 0.18 s, and four times slower than itself on the Mac (0.11 s). Section
  62 had 0.47 to 0.76 s for a 5.9 s sentence behind the window.

### Holding the two to each other, on the Mac

Told the result, the user asked 「兩者一起確認可以提高準確率嗎？」. The reviewing session
measured it on the Mac the same afternoon, over the same 25 recordings: the built-in
recogniser through the app's command mode, the 0.6B through section 61's copy with the
network denied, both corrected with the person's dictionary and rules. Both texts were
held in one script's memory and only counts came out. The two totals were 109 and 86
again.

| | wrong, of 506 |
|---|---|
| the 0.6B alone | 86 |
| the better of the two sentences, every time | 79 |
| the better version at every place where they differ, every time | 75 |
| wrong where both wrote the same | 47 |

- They differ at 36 places, in 19 of the 25. The 0.6B's version is the better at 21 of
  them, the built-in recogniser's at 8, and at 7 the choice changes no count.
- **So a judge that was never wrong would take 11 characters off the 86**, and one that
  can be wrong has to be right more often than the 21 in 29 that always believing the
  0.6B already gets. Nothing here is such a judge: the choices in the table were made
  knowing what had been read.
- No comparing finds the 47.
- What comparing does give is where to look. The other 39 are at places where the two
  differ, so marking those places for the person to choose could be built. It has not
  been asked for, and would ask them to look at every sentence twice.

### Afterwards

The user pressed the button that clears what the measurement left. The repository's
build went back the same afternoon: `c4e7f4c` from the worktree, which was clean and had
the same tree before the build and after it, signed as before, the app's program
4,010,832 bytes and the keyboard's 542,112 as at 14:48, nothing of the trial, the
measurement, MLX or Whisper in either, installed 16:07:50 to 16:07:52. The signed
product and its derived data were deleted. Nothing of the 0.6B's design is begun.

### What is not known

- How it hears this person when they dictate. These are 25 sentences read aloud from a
  list in one sitting, the longest 10.6 s, in one voice.
- How it hears through the phone's microphone. The recordings were made through the
  Mac's.
- Whether these figures hold behind the window. The app was in front throughout;
  section 62 is what there is for behind, on invented sentences.
- Whether they hold a second time, for the seconds and the memory. One run. The counts
  of wrong characters were the Mac's, which is two machines agreeing.
- What a recording of 30 s or a minute of a person's own speech costs: the two long
  ones are invented sentences in a generated voice.
- Why the app's hints change nothing: whether the recogniser ignores them on the
  device, or these sentences hold none of the terms.

## 64. The window that stayed when asked to go from behind another app: shown, and a mend

2026-12-27, afternoon. Section 62 left two readings of the phone's window, asked to go
at 300 s and reported gone at 729 s, a second after the app was in front again: A, that
a stop asked for from behind another app is not carried out, and B, that the window
went and the app heard late. Neither was shown, and it was not called a fault.

**It is A, shown in a simulator, and there is a mend, which is on no phone yet.** A
simulated iPad on iOS 27.3, the app's own code with the count
shortened by a launch argument, the microphone revoked and never asked for. A simulated
iPhone has no such windows, so it is an iPad or nothing.

### A, shown

Before the mend, the count at 15 s:

| the app | what the window did |
|---|---|
| in front | asked at 15 s, gone 0.54 s later, the delegate told |
| behind Settings | asked every second for 47 s; the controller said the window was active each time; no callback; photographed still up a minute later |
| in front again | gone 0.8 s after the app was active |

That is the phone's 300 s and 729 s in small.

### What brings a window down from behind

Two ways were reported by other developers (section 62) and both were tried from behind:

- **The controller's `contentSource` set to nil**: the window went in 0.84 s and the
  delegate was told that it had stopped.
- The controller let go: the window left the screen, and nothing was told to anybody.

Apple's pages, read on 2026-12-27. `stopPictureInPicture()`: "Stops Picture in Picture,
if active.", and "Regardless of how Picture in Picture stops, the controller calls the
delegate's pictureInPictureControllerWillStopPictureInPicture(_:) method." Nothing about
an app that is not in front. `contentSource`: "You can change a content source while a
Picture in Picture session is active, but only if the new content source is ready for
display. If it isn't ready, the session ends immediately." Nothing about nil, and nothing
on any of six pages about using a layer a second time.

- `developer.apple.com/documentation/avkit/avpictureinpicturecontroller/stoppictureinpicture()`
- `developer.apple.com/documentation/avkit/avpictureinpicturecontroller/contentsource-swift.property`

### The mend

`StandingBy.asking(inFront:askedBefore:)`, in the package with its tests: the window is
asked the ordinary way first, wherever the app is; one that has stayed, with the app not
in front, has its picture taken away. **In front nothing is different**, however often
it is asked. `Standby.end` follows it, and once the picture is gone believes the
controller's own word as well as the delegate's.

**The first form of it was wrong, and only a photograph showed it.** The picture was
given back to the same layer as soon as the window had gone. A window was possible
again within 4 ms, went up at the next tap, and was black: no name, no word. The log
had nothing wrong in it, and the layer said it was rendering. Six ways of giving the
picture back were tried, the middle of the window measured in each photograph, where
the card with its words measures 51.8 and black is 0:

| how the picture was given back | the next window |
|---|---|
| the same layer, at once | black |
| the same layer, flushed first | black |
| the same layer, flushed afterwards with its image removed | black |
| the same layer, a new controller | black |
| the same layer, only once the app was in front | black |
| **a new layer and a new controller** | **the card, 51.8** |
| (no mend: brought down in front the ordinary way, put up again) | the card, 51.8 |

So a layer whose window was brought down that way is not used again. `CardView` now
holds the layer in a view of its own and replaces it (`renew`); the app's screen holds
`CardView` and does not see the change.

### The mend, one run of the app, four windows

| | up | asked | how | gone | the window |
|---|---|---|---|---|---|
| 1 | 16:25:13.86 | 16:25:28.86 behind, again 16:25:29.86 | picture taken away | 16:25:30.70 | the card |
| 2 | 16:25:43.10 | 16:25:58.10 in front | the ordinary way | 16:25:58.63 | the card, on a new layer |
| 3 | 16:26:11.49 | 16:26:26.49 behind, again 16:26:27.49 | picture taken away | 16:26:28.34 | the card, on window 2's layer |
| 4 | 16:26:37.77 | | | | the card, on a new layer |

Behind, the window is gone 1.85 s after the count runs out: a second for the ordinary
asking to be seen to fail, and 0.84 s. In front it is 0.53 s, as before the mend. The
app was never reopened. Photographed at every step: the window gone from over Settings,
the app's own card saying 沒有待命 on its new layer, and each next window with its
words. No crash report.

On the Mac: the three new tests and the rest of the package's, 811 in all, pass; the
linter is quiet; a release build for a phone, unsigned, compiles the code and has none
of the rehearsal's names in it.

### What is not known

- **A phone.** All of this is a simulated iPad. That a stop from behind is ignored on
  the phone is section 62's reading A and fits what was seen there; that taking the
  picture away brings the window down on the phone is other developers' report and
  nothing seen here.
- Whether a phone's second window would have been black. The new layer makes it not
  matter.
- An app that is neither in front nor behind: the app switcher, the notification list
  pulled down. The rule treats it as not in front.
- A press of the key in the second between the asking and the going. As before the
  mend, in front or behind.
- Why the stop is ignored, and whether it will go on being. The mend does not depend on
  it: where the ordinary way works, the window is gone before the second asking.

## 65. The engine made ready for a phone: an error of MLX's thrown, the model let go, shorter pieces, nothing fetched

2026-12-27, evening. Step 1 of the design for the 0.6B on the phone, and the only step
that changes the Mac's default engine. On the Mac and nowhere else: nothing signed,
nothing near a phone, and every run of the builder's with the network denied by the
system.

**What changed in `Qwen3ASREngine`, and what did not.** Four things are new. An error
of MLX's at one of the three places where a decode makes it compute is thrown and no
longer ends the program. `release()` lets the model go. The longest piece decoded in one
go is a parameter, a minute unless given. And an engine may be made not to download.
`published` is as it was: the 0.6B is not in it, because the download is not built
and a phone without the model would begin to fetch a gigabyte. What the engine writes
did not change by one token.

### The same tokens

34 recordings: this person's 25, read where they are, the two fixtures and seven
invented ones from 5.9 s to 121.6 s. For each, through the model and through the engine:
the count of tokens and a hash of them, whether the decode was cut short, the bits of
the no-speech score, the count of characters and segments and a hash of the text. 69
lines for a model, no word that was said in any.

| | lines that differ, before against after |
|---|---|
| Qwen3-ASR 1.7B, 8-bit | 0 of 69 |
| Qwen3-ASR 0.6B, 8-bit | 0 of 69 |

Run three times: the code before, the code as first changed, and the code as handed to
review. The review then moved one thing, `settle` below, and compared the words written
for the same 34 recordings through the 1.7B, by hash, between a build with it and one
without: the same in all 34.

`bench`, release build, the 1.7B:

| | recognised | corrected | exact | median | slowest | speed |
|---|---|---|---|---|---|---|
| section 61 | 16.4% | 15.4% | 7/25 | 0.22 s | 0.33 s | 27x |
| now, first run | 16.4% | 15.4% | 7/25 | 0.22 s | 0.40 s | 26x |
| now, second run | 16.4% | 15.4% | 7/25 | 0.22 s | 0.34 s | 27x |
| as committed, three runs | 16.4% | 15.4% | 7/25 | 0.23 s | 0.34 to 0.36 s | 25x to 27x |

The last row was run turn about with a build that differs from it in `settle` alone,
which had 0.22, 0.23 and 0.23 s. A run made straight after a compilation had 0.34 s, so
a slow figure is asked for again before it is believed.

### An error of MLX's

MLX's answer to an error nobody asked to hear of is `fatalError`. A decode makes MLX
compute at three places and only there: the prompt read through, each step begun, each
token read. Each is now asked inside `withError`, and what MLX says is thrown before
anything reads what was to be computed. The engine gives back what the attempt held and
throws `TranscriptionError.underlying` with MLX's words. The model is not touched.

**Rehearsed, and with an error that is not the one feared.** Nobody has seen a command
buffer refused with this MLX, and this Mac's graphics processor was not to be hung to
make one. What can be made to order is an operation on the CPU stream that fails when
it is computed: the inverse of a matrix of zeros. The Cholesky factor of a matrix that
has none was tried first, and MLX computes that without a word, whatever its source
says. MLX carries such a failure to whatever on the graphics processor waits for it,
and from there to whoever waits for that, which is the road a weights file that cannot
be read would take as well. Put in the way of each place in turn, on the installed
1.7B:

| where | what the sentence did | the next sentence | the one after |
|---|---|---|---|
| the prompt read through | threw in 0.14 s | the same text as before | the same |
| a step begun | threw in 0.18 s | the same | the same |
| a token read | threw in 0.19 s | the same | the same |

What was thrown each time: `MLX Error: [Inverse::eval_cpu] LU factorization failed with
error code 1`. **MLX ends everything it says with where its source was on the machine
that built the program**, here `at …/mlx-c/mlx/c/transforms.cpp:15`, which on a build
made on somebody's own machine is a path under their home folder. The Mac's app logs why
a model would not load and shows it in the settings, so the engine leaves that tail off
(`words(for:)`).

Limits. One error, of one kind, on one machine. An error of MLX's anywhere but those
three places ends the program as before; a decode has no other place where it
computes, and a load computes for the first time at the first of them.

### A failure nobody read, found in the review

A decode that writes text ends with a step begun and thrown away, because the next step
is begun before the token that ends the sentence is read. By MLX's source a failure stays with
the stream it happened on until somebody waits there, and the next decode is that
somebody. As first written the engine waited after a decode that had failed, which is
after its failure had been read: the rehearsal above came out the same with that waiting
taken away. So the failing operation was put in the way of the last step only:

| | the sentence whose last step failed | the next | the one after |
|---|---|---|---|
| waiting after a failed decode | written, the same text | **refused, for the failure of the one before**, three times of three | the same text |
| waiting at the beginning of every decode | written, the same text | the same text | |

`settle` is at the beginning of every decode now, and nowhere else. A test holds it and
fails without it. By then the step has as a rule ended long ago, and the waiting does not
show in the time: see the table of `bench` runs.

### The model let go

The 0.6B, in megabytes. MLX's own count is nothing the moment `release()` returns. The
system's count of the process, which is what a phone goes by, follows:

| | after a sentence | with none said |
|---|---|---|
| loaded | 1233 to 1258 | 1230 to 1241 |
| let go, at once | 563 to 581 | 894 to 942 |
| a tenth of a second on | 172 to 197 | 176 to 203 |
| a second and a half on | 83 to 92 | 81 to 89 |

Three loads and three lettings go in one process, both ways. The last figure rose from
81 to 89 and from 83 to 92 over the three, which is small and is not nothing. Loading
again took 0.6 s, and the sentence after it was written as before. **On the Mac.** How
long a phone takes to give the memory back is not known, and nothing may count on it
being back the moment the call returns.

### Shorter pieces

The engine's own parameter, one process for each figure, the 0.6B. Peak of the process
by the system's count, in megabytes, and seconds for the recording:

| recording | one minute | 30 s | 20 s |
|---|---|---|---|
| 30.0 s | 2306, 3.1 s | 2306, 3.0 s | 2204, 3.1 s |
| 59.5 s | 2757, 6.3 s | 2264, 6.1 s | 2186, 6.2 s |
| 121.6 s | 2743, 12.3 s | 2311, 12.6 s | 2192, 12.5 s |

Unoptimised, so the seconds are for comparing along a row and not for what a sentence
takes. The 1.7B on the 121.6 s recording: 4312 at a minute, 3865 at 30.

**A recording of 59.5 s at 30 is three pieces, not two**: 26.1, 28.8 and 4.6 s. The
quiet moment is looked for in the last five seconds before the limit, so two pieces
reach 57.6 s at the most and the rest is a piece of its own, closed with its own full
stop (backlog 18f). The pieces, in seconds:

| recording | one minute | 30 s | 20 s |
|---|---|---|---|
| 30.0 s | 30.0 | 30.0 | 18.3, 11.7 |
| 59.5 s | 59.5 | 26.1, 28.8, 4.6 | 18.3, 16.3, 18.2, 6.7 |
| 121.6 s | 58.8, 56.9, 5.9 | 26.1, 28.8, 29.8, 29.0, 8.0 | seven, 15.9 to 18.3 |

Full stops written, at a minute, 30 and 20: 6, 6, 8; 12, 13, 13; 25, 24, 26.
Characters: 129 each; 257, 256, 256; 522, 522, 523. The texts were not compared word
for word here.

### Nothing fetched

With `mayDownload: false`, `prepare` loads what is in the models folder or throws.
Held by a watch on every HTTPS request the shared session is asked for, which a first
test shows does see the engine's own way of fetching, on an address that cannot
resolve. A model the engine knows how to fetch and has not got: nothing asked, no
folder made. One that is there and will not load: nothing asked, and its files as
they were. And a load that fails now says why. It used to be swallowed, and a model
of a person's own that would not load was called one that is not known.

### What this does not show

- Any of it on a phone.
- A refusal of the graphics processor: see above.
- That the 0.6B is fit to be chosen on the Mac. It loads from a folder it is put in,
  as any model does, and is in no list.

825 tests pass, which is 811 and fourteen new ones. Three of the fourteen need the
installed model and are skipped without it, as the five before them are.

## 66. The 0.6B joined to the phone app: what it adds for somebody who never chooses it

2026-12-27, in a simulator and from builds for a phone that were unsigned and never
installed. Step 4 of the design. Nothing here ran on a phone.

| | before (`ae02682`) | with the 0.6B joined |
|---|---|---|
| the app's program | 4,042,504 bytes | 28,896,080 |
| the whole app | 6,008 KB | 35,720 KB |
| the keyboard's program | 579,016 bytes | 634,008 |
| `mlx`, `Qwen`, `URLSession` in the keyboard's strings | 0, 0, 0 | 0, 0, 0 |
| `URLSession` in the app's strings | 0 | 1 |
| initialisers run when the app's program is loaded | 0 | 6 |

Release builds. The model itself is not in the app: it is a gigabyte beside it, put there
or not.

- **Nothing is made for somebody who never chose.** Held by a test that says every event
  to the runner three times and counts no engine made, and by the log of the simulator's
  launches: `the model's engine was made` is in those where it was chosen, with its files
  there and room for it, and in no other.
- **MLX still runs a little for everybody**, because it is linked: six of its files have
  something to set up when the program is loaded. By their source that is a default error
  handler, the number of processors (twice), an empty string, numeric limits and a table
  of class and selector names. None makes a graphics device, starts a thread or reads a
  file; the device is made by the first thing asked of it.
- **The one `URLSession` is the engine's download**, which the phone's engine is made
  without the right to (`mayDownload: false`, section 65).
- The keyboard grew by 54,992 bytes, because the new values are in the target it links.
  It calls none of them.

### What a stand-in hid

MLX does not run in a simulator, so something stands in for the model there. It wrote its
sentence in Traditional. Qwen3-ASR writes Simplified, and the card shows 聽到的是 with the
engine's own text whenever that differs from the result: on a phone that would have been
every sentence, with a second one under it in Simplified. No photograph could show it, and
reading the code did. The stand-in writes Simplified now, and what was heard is given in
Traditional and only when a word was changed (`Pipeline.heard`).

### What this does not show

- The sixteen lines that ask the real engine (`ModelOnThePhone`). They compile for a
  phone and have never run.
- What a program seven times the size and six initialisers cost a launch on a phone.
- The window: no simulator here has one, and what changed in `Standby` was read and not
  run.

912 tests pass, which is 888 and twenty-four new ones: 23 hold the runner, with a scripted
model and a scripted clock, and one what was heard. The runner was broken 27 ways, one at
a time, and each was caught.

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

## 68. The 0.6B's files on a phone: held to the published ones, and a load that ends the app

2026-12-27, on the Mac and in a simulator. The stage after section 66: what the app needs
before a gigabyte is put on anybody's phone. Nothing here ran on a phone, nothing was
signed and nothing was fetched.

**The files.** They come over a cable, where nobody checks them, and a file cut short that
is handed to MLX as weights is the app's end. So the app holds the five to the sizes and
SHA-256 they were published with before the model can be chosen (`ModelFiles`). Reading the
gigabyte took 0.44 to 0.48 s in a simulator, off the main thread; on a phone it is not
measured. What was found is written down beside the folder, and after that a glance at
sizes and dates is enough.

**A load that ends the app.** The model is loaded whenever the app comes to the screen, so
a load that ended the app would end it at every opening, and nobody could reach the sheet
to choose the built-in recogniser. A file is there while a load is under way and the app
has its place. Rehearsed in a simulator by ending the app from outside in the middle of a
load: the next launch found the file, chose the built-in recogniser again, said so and made
no engine; the one after loaded nothing; chosen again, it loaded.

| | with the 0.6B joined (section 66) | with this stage |
|---|---|---|
| the app's program | 28,896,080 bytes | 29,250,048 |
| the whole app | 35,720 KB | 36,072 KB |
| the keyboard's program | 634,008 bytes | 638,560 |
| `mlx`, `Qwen`, `URLSession` in the keyboard's strings | 0, 0, 0 | 0, 0, 0 |

Release builds, unsigned, before the review's changes below; they add a few lines.

### What the review found

- **A model that hangs could not be deleted.** Deleting waited for the model to end what it
  was doing, and one that hangs does not. In a simulator, with a stand-in that never
  answers, the five files were all there eighteen seconds after 刪掉模型, and the button was
  off until the app was opened anew. That is the moment somebody deletes a model. It waits
  ten seconds at the most now, twice what a load took on the phone, and not at all for a
  model that was given up; the same rehearsal deleted all five 10.1 s after the press. A
  file that is open can be read to its end by whoever has it open, so nothing under way is
  harmed.
- **A file found wrong and copied again could have stayed wrong.** The record went by the
  date a file carries, which a tool that copies may set to the original's. It goes by the
  disk's own date of the last change now, which nothing can set. Whether `devicectl` keeps
  the original's date is not known here. The first test written for this passed with the old
  way too, because a date read back is rounded; it uses a whole second now, and fails.
- **The app said in one place only that it had taken a choice back**: in the sheet, where
  nobody had a reason to look. The run that does it says so on the main screen as well.

### The conversion of section 67, with iOS's own word division

`main` was merged the same evening and brought section 67's conversion, which asks the
system where words end, and that is the phone's system there and not the Mac's. The same
program was built for both and given the same text, iOS 27.3's in a simulator:

| | strings | wrong on the Mac | wrong on iOS | that differ between the two |
|---|---|---|---|---|
| macOS's own Taiwanese strings | 122,945 | 2,379 | 2,379 | 0 |
| everyday sentences, which must all be right | 447 | 0 | 0 | 0 |
| sentences of the kind people say | 252 | 11 | 11 | 0 |
| short ones | 227 | 7 | 7 | 0 |
| words | 714 | 46 | 46 | 0 |
| the apps' own strings | 878 | 27 | 27 | 0 |

So what is measured of the conversion on the Mac holds for a phone with that system.

### What this does not show

- `Scripts/phone-model.sh --to-phone`, which had not run when this was written (it has
  since, section 69). Its other half had, on the real files (5 of 5, 1011 MB) and on
  invented ones that were wrong in four ways.
- What reading the files costs a phone, and what a load that a phone ends looks like.
- **A mark pressed by a finger.** Nothing presses the glass of a simulator, so each was
  opened by a launch argument that does what the press does.
- That a backup leaves the folder out. The app sets the mark on the models folder and reads
  it back, and nothing here can see a backup.

957 tests pass, and 1,012 with `main` merged. The stage's logic was broken 57 ways by its
builder and four more in the review, one at a time. Three were not caught at first: two
tests were added or made strict, and a branch that nothing reached was taken out.

## 69. The 0.6B in the app on the phone, and new signing before the old had ended

2026-12-27, 21:10 to 21:21, on the user's word for all three: the install, the gigabyte
copied, and new profiles from Apple with their account, 「可以，手機接上了，裝好跟我說」.
It is the first run on a phone of what sections 65, 66 and 68 built.

**New profiles came with five days left on the old.** The two made on 2026-12-25 were
moved out of `~/Library/Developer/Xcode/UserData/Provisioning Profiles`, so that the build
would not find them, and a build with `-allowProvisioningUpdates` for
`generic/platform=iOS` brought two new ones, which end seven days after it: 2027-01-03,
13:11 UTC. Nothing was registered, no sign-in and no password was asked for, and the phone
was not named to the build. With the old ones left where they were it has not been tried.

**The copy.** `Scripts/phone-model.sh --to-phone` ran for the first time: 30 s for the
fingerprints on the Mac, a listing of the folder, 1011 MB copied and the listing again,
and five of five at their sizes. What it had guessed of `devicectl` held: a folder that is
there can be listed, and the names and sizes stand in what `device info files` writes. What
it does about a folder that is not there has not run.

**The app.** Release from `b8947cb`, installed over the build that was there. In the
picture the user sent, 辨識 says Qwen3-ASR 0.6B and 已載入, and the sentence they had just
said was written by it: its card does not say that the built-in recogniser wrote it, and
the sentence ends in a full stop, which that one never writes. So on a phone the five files
were read and found right, the model could be chosen and was loaded, and the lines that ask
the real one, compiled until then and never run, have run.

By the user's word that sentence was exactly what they had said. A few minutes later they
dictated a message with the key, the window up and another app in front: three sentences,
each closed by a full stop, and one term misheard. So the model writes behind the window in
this app too, and not in a trial build alone.

Not known yet: what reading the files, the load and a sentence took, which 測試資訊 and
the log say and nobody has read out; how it does over some days and many sentences; and
whether a mark opens under a finger.

**The next day, the same way.** 2026-12-28, 14:51 to 14:52, on the user's word for new
signing and the install: Release from `5c5c8e6`, the keyboard with the round button. The
two profiles of the evening before were moved aside, the signed build took 17 s and
brought two new ones, ending 2027-01-04, 06:51 UTC. The model was not copied again and was
there: the first sentence they dictated with the new keyboard ends in the full stop that
only the model writes. So its files stay through an install over the app.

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

## 71. A press with the app not standing by: to the app, listening at once, and back by itself

2026-12-28 and 29. The user asked, in their own words: 「如果當沒有按，當沒有待命的時候，
能不能自己切到 APP 上，然後再切回來到原本的畫面，並且開始可以錄製聲音。」 And, of the
product they had named before: 「那 Typeless 是怎麼做到的呢？」 They were told what it
would rest on and what that may cost, chose it, and said standing by should then last ten
minutes and not longer: 「就照第一個做吧，然後不用延長那麼長，大概10分鐘應該就夠了。」

**It is built, tested as values and run in two simulators. It went onto the user's phone
on 2026-12-29, a build of `7fdb2db` with the signing that was there, and no press of it
there has been reported yet. The part of it that matters most could not be tried off a
phone**: a simulator's record never names the app the keyboard is in. What follows says
which is which.

### What it rests on, and what the user was told

Going back to the app a person came from is not something Apple offers. A keyboard may
open its own app (section 52), and nothing sends the person back but the system's own
arrow. What is built here uses two things Apple has not published, and the user's yes is
for these two and no other:

- **Learning which app the keyboard is in.** The keyboard reads one number, the process
  number of the app it is shown in (`_hostProcessIdentifier` on its own controller). The
  app reads the system's record of whose keyboard was last up (`_UIRemoteKeyboards`,
  `currentState`): a name and a process number.
- **Opening that app again**, as it was left (`LSApplicationWorkspace`,
  `openApplicationWithBundleID:`).

The costs they were told, which are therefore promises: it may stop working with an
update of iOS, and then the app stays in front, they swipe right along the bottom edge,
and the recording is not broken off; the App Store may refuse it; and SayingType learns
which app they were in, uses that only to go back, and neither keeps nor sends it.

### What others wrote, and what was taken from each

Six descriptions were read, of five pull requests and one issue in five projects.
**Their prose and not their code**: no changed file of any of them was opened, and what
is in this repository was written here.

- **dictus-ios, pull request 538** (getdictus). That a keyboard cannot learn its host
  from its own controller any more, and that the record can be behind: over 16
  appearances of the keyboard on an iPhone 15 Pro Max with iOS 26.6.1 it named an app
  the person had left on 7 lines of 190 and in 4 of those never caught up, while the
  keyboard's own process number was right at once 16 times of 16. So a name is
  believed only by its number, which turns a wrong answer into a missing one. Taken:
  that rule (`HostPairing`), recording before leaving, and that nothing of it is kept,
  since the system uses a process number again. **Not taken: the way they wake the
  record in the keyboard**, which replaces a method of UIKit's as the keyboard's
  program loads.
- **dictus-ios, issue 853.** A return made 0.25 s after launch, an audio session that
  took 2.8 s that day, and so a microphone asked for from behind another app and
  refused. Taken: **the app leaves only when the microphone is listening and the
  window is up**, however long that takes, and stays if it takes too long.
- **openwhispr, pull request 2365** (OpenWhispr). That since iOS 26.4 the keyboard's own
  properties name no host, and that the app itself can read the record, which named the
  host some 0.65 s after a cold launch on an iPhone 16 Pro with iOS 26.6.2, the return
  then coming with no question from the system. Taken: reading the record in the app,
  each name looked up before it is used, and a screen that says the app is going back.
- **pulpo, pull request 853** (IsaacThoman). That the call by identifier is passed over
  when it is made while the app is still coming forward, and that half a second in
  front mends it; that Safari comes back with its field not in use and Messages with
  it in use; and that an app cannot press the system's own arrow. Tried by its author
  in a simulator only. Taken: `Trip.settle`, 0.5 s, and the eight seconds a keyboard
  is given to come up (below).
- **typr, pull request 71** (hrudek). The order: by identifier, then by an address of
  the other app's that only brings it forward, then a line that says how to go back;
  no trip from a field of the app's own; and that a share sheet, a notification's reply
  and Spotlight close when they are left, with what was typed in them. Its author had
  neither compiled nor run it. Taken: the order, and the refusal in the app's own field.
- **blurt, pull request 311** (AssemblyAI). **The only account read of how the product
  the user named does it**: its author writes that with standing by off the press opens
  the app, which puts up its picture-in-picture window and opens the other app again by
  identifier, "what Typeless does, seen in its logs", on an iPhone 13 with iOS 18.7.8.
  That is one person's reading of another product's log, and nothing of that product
  was looked at here.

Three of them put the other app's name in the address the keyboard opens its app by.
**Here the name is never in an address**, since the system may log one: the keyboard
gives a number, in the request, and the name is learnt in the app.

### What was built

1. **The press.** With the app not standing by, the keyboard leaves a request for a
   trip in the shared folder, with the process number of the app it is in, and opens
   SayingType by its address. **The address means nothing**: any program can open it,
   what stands after its name is not read, and what is acted on is the request, taken
   out of the folder first and held to its age. A request for a trip is good for 3 s
   from the press (`KeyAnswer.longestTrip`). **So a launch that takes longer than that
   ends in the ordinary screen, with no microphone**: the person presses again, and by
   then the app is running.
2. **In front.** The microphone is asked for first, then the window once it listens,
   and the name meanwhile. The app goes back when all three are there and it has been
   in front for half a second, by identifier. If that call is missing, or the app is
   still in front 0.7 s after it, the second way: the other app's address, for the four
   apps that have one here. `Trip` is that, as a value: facts in, what to do out.
3. **Back in the field.** The keyboard that comes up, which may be a new program,
   reads that the app listens for a press no keyboard has taken, takes it, and from
   then on it is that keyboard's own: red, the clock, the ring, and a press that ends
   it and types the sentence. It takes it only when it is in the app the press was
   made in, where both numbers are known, and otherwise is the first to come up.
4. **When any of it fails**: the name not known, a call missing, the window refused,
   the return not obeyed. The app stays in front, still recording, with one line,
   從螢幕底部往右滑，回到原本的 app, and a small 取消. Nothing on that screen looks like
   the way to finish, which is what went wrong in the trial of section 52.
5. **Afterwards the app is standing by**, and the next sentence needs no trip.

What holds at every step:

- **Every way the microphone closes still holds.** In front, the app's own screen
  shows the recording and the two-minute limit applies. From the moment the app is no
  longer the one in front, a keyboard has 8 s to say for the first time that it is
  there for that press (`KeyWatch.longestUntaken`), once, and 3 s after that as for any
  recording a key began. None in that time: the recording ends and the sentence stays
  in the app. A recording that could not take a window with it ends when the app
  leaves the front, like any other.
- **A trip is not cancelled by the keyboard going away**, which is what a trip is. A
  keyboard that is still on the screen 2 s after it opened the app, and has read that
  the app has nothing for it, withdraws the request and says SayingType 沒有打開.
- **No trip** without Full Access, from a field of SayingType itself, or while the app
  has a sentence in hand; a line under the button says which.
- **取消 keeps the sentence** in the app's list, as the key's own cancel does.
- **The tap and the model are the app's own button's**: a trip begins its recording by
  the same call, so the phone taps once when it listens, and a chosen model is loaded
  as the app comes to the front, with the built-in recogniser writing whatever it is
  not ready for (section 66).
- **Nothing unpublished is touched until a trip first needs it.** Every name is looked
  up and every method held to its shape before it is called: the class, the selector,
  how many things it takes and what kind of thing it gives. **That does not catch a
  method that is there, looks the same and raises**: the program would stop. So an
  ordinary launch, and standing by at a tap, look up nothing; the worst a release of
  iOS can then do is end a trip. In the keyboard, where a crash ends the person's
  typing, one number is read and nothing else: at the press, and when a recording
  waits that says which app it was asked from, and not twice a second.
- **Which app it was is in one field of the app's memory** from the look that believed
  it until the return is decided, and nowhere else: not in the request, the address, a
  file, the log or 測試資訊.

**What was left out on purpose.** Nothing runs as the keyboard's program loads and no
method is replaced, so the keyboard cannot tell a field that closes when it is left
from any other. **A trip from Spotlight, a share sheet or a notification's reply
closes that place, and what was typed there is lost.** The reviewing session decided
that, and told the user of the cost on 2026-12-28. Backlog P23.

### The second way's four addresses

By the app's own published call, `open`, for an app whose address only brings it
forward. An address that begins a message or opens a page would change what the person
had in front of them, so Safari has none here, and neither has any app whose every
address acts.

| app | address | where it comes from | tried |
|---|---|---|---|
| WhatsApp | `whatsapp://app` | its maker's help page on links | by nobody here |
| Slack | `slack://open` | its maker's documentation, "Open Slack" | by nobody here |
| Messages | `ichat://` | Apple publishes nothing; the app declares it | in a simulator, below |
| Notes | `mobilenotes://` | repute alone; Apple publishes nothing and a simulator has no Notes | by nobody |

Read and left out: LINE, whose maker has withdrawn `line://` and whose published forms
all go somewhere; Telegram, whose every published link acts; Messenger, WeChat, Discord
and Signal, which publish nothing that only opens them.

**Messages, in the iPhone simulator on iOS 27.3.** `sms:`, which Apple's own page calls
"Launch Messages App" when it has no number, opened a new-message sheet over the list:
out. `ichat://` brought Messages forward as it had been left three times of three: the
list, a conversation with its field in use and the keyboard up, and a new message with
somebody already entered. A new-message sheet with nothing in it was closed by it, and
is closed just the same by going to another app and back with no address at all. A trip
whose first way was said to be missing went back to a conversation by `ichat://` and
typed its sentence in the field there.

### What the simulators showed

An iPhone 18 Pro Max and an iPad mini, both simulated, iOS 27.3, debug builds, on
2026-12-28 and 29. **No simulator build has a microphone in it** (`NoMicrophone`,
always, with no switch): it answers 0.2 s after it is asked and hears silence, and a
stand-in writes the sentence. A simulated iPhone has no picture in picture, so the
window there is a stand-in too, up 0.4 s after it is asked for; the iPad's is real.
So the times below say what the app's own steps add, and not what a phone's microphone
and window take. The presses were made by a test that taps the keyboard's button, kept
outside the repository.

**The record never names the other app there.** Read every 50 ms from launch, cold and
warm: nobody, and then SayingType itself, with a process number of zero, and no other
name at any moment. So in a simulator every real trip ends at step 4, and what follows
"which app" was run with a stand-in for the record's answer, in a simulator's debug
build and nowhere else (`-SayingTypeDemoHost`), and only where the keyboard had given
its number. **The keyboard's own number was given every time.** The two ways back, the
keyboard that takes the recording and the sentence it types were then the real ones.

A trip from the search field of Settings, in milliseconds. The first figure is from
the press to the trip beginning; the rest are counted from there.

| | began after the press | listening | window up | asked back | keyboard took it | behind |
|---|---|---|---|---|---|---|
| iPhone, app not running | 1652 | 242 | 741 | 741 | about 1020 | 1582 |
| iPhone, app running, not standing by | 503 | 301 | 800 | 800 | about 1020 | 1620 |
| iPad, real window, app not running | 1884 | 341 | 1040 | 1040 | see below | 1791 |
| the same again | 1814 | 259 | 859 | 859 | see below | 1616 |

- **From the press to a red button back in the field: about 2.7 s with the app not
  running and about 1.5 s with it running**, of which the launch is 1.1 s. The call by
  identifier said yes each time. Safari, once, cold: the same shape, back with its
  field in use, and the sentence typed there.
- **The window went up on the iPad with no tap in the app**, 0.6 and 0.7 s after it was
  asked for, both times. That is the one thing a simulator could say about the question
  the whole design hangs on, and it was said with no microphone open.
- The sentence, eight characters, was typed in the field the press was made in, every
  time a keyboard took the recording.
- **A keyboard took the recording 0.7 s after the app stopped being in front, and 0.2 to
  0.3 s once a fault was mended**: at the moment the app is told it is leaving, the
  application object still says it is in use, the app wrote that to the keyboard, and
  the keyboard waited for the next word. The app now says it is not in front from the
  moment it is told.
- **On the iPad the keyboard took the recording and lost it.** The app comes up there
  as a window over the other app, whose keyboard stays in view. The keyboard took the
  recording while the app was covered, half a second later its view had no window, with
  no word from the system that it was going, and it did what a keyboard that leaves its
  field does: it cancelled, and the sentence stayed in the app. Nothing of the kind was
  seen on the simulated iPhone, where the keyboard goes when the app comes up and is
  back before it takes anything. **Not mended**, since it may be the iPad's windows
  alone; a keyboard that took a recording only at its second look would not have lost
  this one.

The address, opened from outside the keyboard, five ways, by a test:

| what was there | what the app did |
|---|---|
| app not running, nothing in the folder | the ordinary screen; `the app's address was opened with no request waiting: nothing done` |
| app running, the address followed by words that ask for a trip and name an app | the same: nothing after the name is read |
| app not running, a request for a trip dated 5 s earlier | the ordinary screen; `a request to trip was not acted on: too old`; the request gone from the folder |
| a fresh request that gives the app's own process number | the ordinary screen; `not acted on: asked from a field of the app's own` |
| a fresh request with another number | a trip: listening 0.3 s after it began, and 3.0 s later staying in front, since nobody was named |

The system asked 要在「SayingType」中打開嗎？ each time the address was opened from
outside. **It did not ask when the keyboard opened it.**

And the rest:

- **From a field of SayingType's own**, with the app not standing by: the button is
  grey, the line says where to switch standing by on, a press leaves no request, and
  the trip's screen never shows.
- **No keyboard for 8 s.** A trip that stayed in front, since nobody was named, was
  left by hand for the home screen with its window. Eight seconds after the app
  stopped being in front the log says `no keyboard came for the trip's recording within
  8 s of the app leaving the front: ended and kept`, and the sentence was on the
  app's list.
- **Nobody named, no stand-in**: the app stays, still recording, the window up 0.75 to
  0.9 s after the trip began, and at 3.0 s the line that says how to go back. 測試資訊
  afterwards: 沒有回去：不知道是哪個 app, 不知道，系統沒有說；鍵盤有給號碼.

### What Apple writes about beginning such a window

Read on 2026-12-29, on Apple's page "Adopting Picture in Picture in a custom player",
under "Handle user-initiated requests":

> Only begin PiP playback in response to user interaction and never programmatically.
> The App Store review team rejects apps that fail to follow this requirement.

The page for `startPictureInPicture()` itself says only "Starts Picture in Picture, if
possible." **A trip begins the window for a press of the keyboard's button and no tap in
the app.** A person did press something, a moment before and in the keyboard; whether
the review team counts that is theirs to say and nothing here can. It changes nothing
for a build on one's own phone, and it is one more thing under backlog P16, beside what
the user was already told: that the store may refuse the whole of this.

### What it adds to the build

Unsigned, for a phone, release, the branch's last commit against this work:

| | before | with the trip |
|---|---|---|
| the app's program | 29,352,000 bytes | 29,655,112 |
| the keyboard's program | 847,952 bytes | 1,001,096 |
| the whole app | 36,388 KB | 36,832 KB |

The keyboard still links nothing of the pipeline, no engine and no network code. Of
the unpublished names its program holds one, `_hostProcessIdentifier`, and the app's
holds the record's and the opening call's and not that one. The stand-ins a simulator's
debug build has are in neither.

### Ten minutes

`StandingBy.longestIdle` is 600 s where it was 300, at the user's word. **A chosen model
is held for as long as the app has its place, in front or behind its window**, so ten
minutes hold it twice as long after the last sentence and no larger: on the phone the
app held 1100 to 1225 MB with the 0.6B loaded and 1776 MB at the most, inside a 20 s
sentence, of the 3375 MB that phone gives it (section 62). Nothing was measured at ten
minutes. The longest the model has been seen held behind the window on a phone is four
minutes, and whether the system ends an app that holds a gigabyte there sooner than one
that holds little is as open as section 62 left it. With the built-in recogniser, which
is what the app uses until a person chooses, nothing of the kind is held.

### A simulator build that can press the key names the team

The build for photographs, signed by nobody, has no entitlements and so no folder
shared with the keyboard: the key cannot be tried in it. To press the key in a
simulator the build has to carry them, which signing it for nobody in particular does
(`CODE_SIGN_IDENTITY=-`). **Such a build holds the team's identifier**, as the head of
`application-identifier` inside each of its programs, **even when it is made from a copy
of the sources with no `Local.xcconfig` and with `DEVELOPMENT_TEAM` given as empty**:
Xcode takes it from its own accounts. Seven files of the one made here held it. So that
product, and the log of the build that made it, are deleted and never shared, like any
product signed for the phone. The unsigned build for a phone made the same day held it
in no file.

### What is not known, and only a phone can say

- **Whether the window goes up with no tap in the app when the microphone is really
  open.** If it does not, every trip ends at step 4 and the next press needs another
  trip. 測試資訊 says 小視窗：沒有，要求了沒上來.
- **Whether the record names the other app on iOS 27.3, and gives a process number that
  is the keyboard's.** In the simulator its number was zero even for the app itself.
  If it gives none on a phone, no name is believed, every trip ends at step 4, and
  測試資訊 says 不知道，號碼少一邊. That is decided then, and not by guessing now.
- Whether the call by identifier is obeyed on a phone, and how long after it the app is
  behind; whether the system asks a question when the keyboard opens the app.
- What a launch takes there, and so how often a first press finds its request too old.
- In which order a keyboard is told that its app is back and that it is on the screen,
  and so how soon it takes the recording.
- Whether Safari, or any app, comes back with its field in use; where each app lands
  after an address; and Notes' address at all.
- What a trip from Spotlight, a share sheet or a notification's reply does to them.
- The head of a sentence: how much is said before the microphone listens. In the
  simulator that was 1.9 s after the press when the app had to be started and 0.8 s
  when it was running, 0.2 s of each the stand-in's.
- Anything about App Review.
