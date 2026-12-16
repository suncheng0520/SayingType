# SayingType

Local-first dictation for Traditional Chinese on Apple Silicon.

Hold a key, speak, release: your speech is transcribed on your own Apple Silicon Mac and
written at the cursor of whatever app you were using, in Traditional Chinese (Taiwan).
Nothing leaves the machine. That is the goal. What exists today is under Status below: the
text pipeline and a command-line transcriber, driven from a terminal, not an app.

## The principle

**Don't rewrite me. Understand me.** What you said is what gets written. The system fixes
what recognition got wrong: proper nouns, book titles, Simplified characters that leaked
in, half-width punctuation, spacing. It does not improve your phrasing, add facts you did
not say, or tidy your argument. Layer priority is fixed, Dictionary before Rule Engine
before LLM, because a deterministic layer can be explained, reverted and tested, and a
probabilistic one cannot.

## An example

This is acceptance case 001, which runs in the test suite. In:

```
我昨天讀奧德賽跟鼠疫，我覺得卡繆對荒謬的處理跟異鄉人有點不同。
```

Out:

```
我昨天讀《奧德賽》和《鼠疫》，我覺得卡繆對「荒謬」的處理跟《異鄉人》有點不同。
```

Look at the two 跟. The first one joins two book titles, so it becomes 和. The second one
joins a verb phrase to a title, and it is left exactly as spoken. A rule that replaced 跟
with 和 everywhere would look like punctuation tidying and would actually be an opinion
about your sentence. That is why rules read dictionary spans and their categories, not raw
strings.

## Status

Built and working today:

- The text pipeline: script normalisation, dictionary resolution, rule engine, in that
  fixed order. Modes `raw` and `correct`.
- `sayingtype correct`, which runs the pipeline on a sentence with no audio involved.
- `sayingtype transcribe`, which goes from an audio file through recognition and the whole
  pipeline. It works end to end. Measured on the synthesised acceptance audio with
  `openai_whisper-small`: 22.5 s cold model load, 1.07 s recognition for 6.6 s of audio,
  19 dictionary terms sent to the decoder as a vocabulary prompt.
- 105 tests in 12 suites pass. Acceptance cases 001 and 002 both pass.

Not built yet:

- The macOS app. No hotkey, no audio capture, no insertion at the cursor. You drive the
  pipeline from the command line.
- Polish mode. The mode exists in the type system and its stage in the pipeline is empty.

## Getting started

Requires macOS on Apple Silicon and a Swift 6 toolchain. Xcode is not needed and no Xcode
project exists; everything is SwiftPM.

```bash
./Scripts/bootstrap-toolchain.sh   # see the note below; you may not need this
source Scripts/env.sh              # once per shell, before any swift command
swift build
```

About that first line. On the machine this was developed on, the Command Line Tools install
ships stale Swift 5.10 `*.private.swiftinterface` files under
`usr/lib/swift/pm/ManifestAPI` and `usr/lib/swift/pm/PluginAPI`. The compiler prefers a
private interface, so `Package.swift` compiles against the 5.10 API and then fails to link,
with `Undefined symbols: PackageDescription.Package.__allocating_init(...)`. The script
mirrors those two directories to `~/.local/swiftpm-fix`, deletes the stale files, and
`Scripts/env.sh` points `SWIFTPM_CUSTOM_LIBS_DIR` at the mirror. No sudo. This is a
workaround for a broken toolchain install, not a property of the project. If `swift build`
works for you without it, skip it. Repairing the install instead
(`sudo rm -rf /Library/Developer/CommandLineTools && xcode-select --install`) removes the
need for it entirely.

Then run the pipeline on text:

```bash
swift run sayingtype correct --profile writing "我昨天讀奧德賽跟鼠疫，我覺得卡繆對荒謬的處理跟異鄉人有點不同。"
```

Or from an audio file, which downloads `openai_whisper-small` on first use:

```bash
swift run sayingtype transcribe Tests/Fixtures/audio/acceptance-001.wav
```

## Seeing what changed

`--explain` prints the corrected text on stdout and one line per edit on stderr, naming the
layer and the rule or dictionary category responsible:

```
$ swift run sayingtype correct --profile writing --explain "我昨天讀奧德賽跟鼠疫，我覺得卡繆對荒謬的處理跟異鄉人有點不同。"
我昨天讀《奧德賽》和《鼠疫》，我覺得卡繆對「荒謬」的處理跟《異鄉人》有點不同。

  奧德賽 -> 《奧德賽》   [dictionary: books]
  跟 -> 和   [rule: conjunction.between-same-category-titles]
  鼠疫 -> 《鼠疫》   [dictionary: books]
  荒謬 -> 「荒謬」   [dictionary: concepts]
  異鄉人 -> 《異鄉人》   [dictionary: books]
```

Five edits, and 卡繆 is not among them, because it was already correct.

## The dictionary

Plain YAML at the repository root, one file per category. The top-level key is the category
name, and rules match on it. From `dictionary/books.yaml`:

```yaml
books:
  - canonical: "《鼠疫》"
    aliases:
      - "鼠疫"
Your own vocabulary does not belong in a public repository: it names the people you know.
It lives in `~/Library/Application Support/SayingType/dictionary/`, in the same format, and
is loaded after everything above, so on a conflict your spelling wins. If you already keep a
list of terms and a list of corrections somewhere else, `sayingtype import-vocabulary --terms
terms.yaml --corrections corrections.yaml` converts them, and can be run again whenever they
change.

    match: exact      # 鼠疫 collides with 數億 / 樹葉; never match this one by sound
    note: "Camus, La Peste"
```

To add a term, append an entry to the right file, or create `dictionary/projects/<name>.yaml`
for terms that are only correct inside one project. Load order is `global.yaml`, then the
topic files, then `projects/`, and later entries win.

`match` is per entry, not a global threshold, and that is a measured decision. A phonetic
metric was prototyped and scored against real confusions: the worst pair we must match,
奧拉馬 against 歐拉馬, scored 0.783, while the worst pair we must not match, 異鄉人 against
一箱人, scored 0.967. The classes do not separate by any threshold, because Mandarin is
dense in homophones. So each entry declares its own policy, exact matches apply silently,
and anything less certain will be surfaced as a suggestion rather than written into your
text.

## Tests

```bash
./Scripts/test.sh                                      # everything
./Scripts/test.sh --filter DictionaryResolutionTests   # one suite
```

Use the script rather than bare `swift test`. On this toolchain an incremental `swift test`
intermittently plans the compile without the Swift Testing macro plugin and fails with
`plugin for module 'TestingMacros' not found` even when nothing changed. The script passes
`-plugin-path` explicitly so every run behaves like a clean one.

Acceptance cases live in `Tests/Fixtures/acceptance/` as YAML data, not as strings inside a
test file, so adding a case does not mean writing a test. Every case that runs is also
checked for idempotence and for inventing no content.

## Read more

- `PRODUCT.md` what the product is, who it is for, and what it refuses to do.
- `ARCHITECTURE.md` the pipeline, the module boundaries, and what was learned from the
  projects that were studied.
- `ROADMAP.md` the milestones in order, each one runnable end to end.
- `AGENTS.md` the rules a contributor or coding agent may not break, with the reasoning.
- `docs/measurements.md` the evidence base. Every number in it came from running code on a
  real machine, including the negative results.
- `docs/backlog.md` the work items, grouped by milestone.

## Licence

MIT. See `LICENSE`.

Other dictation and speech projects were studied for architecture, user experience and
feature design. No code was copied from any of them, and code from different projects was
never blended. Every dependency is MIT or Apache-2.0.
