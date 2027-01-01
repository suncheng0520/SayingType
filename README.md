# SayingType

**Speak as you think.**

English | [繁體中文](README.zh-TW.md)

Local-first dictation for Traditional Chinese on Apple Silicon.

Hold a key, speak, release: your speech is transcribed on your own Apple Silicon Mac and
written at the cursor of whatever app you were using, in Traditional Chinese (Taiwan).
Nothing leaves the machine. That is the goal. What exists today is under Status below.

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
  pipeline. It works end to end.
- Two engines. The default is Qwen3-ASR 1.7B on MLX, written in this repository against
  mlx-swift, not wrapped: tokenizer, audio features, both networks and a download checked
  by SHA-256. The other is OpenAI's large-v3-turbo through WhisperKit, chosen with
  `--model openai_whisper-large-v3-v20240930` or in the app's settings. Measured on one
  person's voice, 25 sentences, the two are as accurate as each other: 15.4% and 15.0% of
  characters wrong after correction, about eleven points of which are the reader leaving
  the script.
  Qwen3-ASR answers in 0.23 s where Whisper takes 0.87 s, and it keeps its text and its
  punctuation when the speaker pauses, where Whisper lost commas and sometimes the end of
  what was said. That, and its being what the person measured chose to dictate with, is
  why it is the default. One voice has been measured. Silence comes back as nothing from either.
  [docs/measurements.md](docs/measurements.md) sections 24, 25 and 34.
- A third engine, the recogniser built into macOS, on-device only and with nothing to
  download. It is the quickest, 0.15 s, and the least accurate on the same 25 sentences,
  21.5% of characters wrong, most of the difference in English words and figures. It
  never writes a full stop. It answers in pieces, divided where the speaker pauses, and
  all of them are kept; section 43.
- `sayingtype bench-record` and `sayingtype bench`, which record you reading sentences and
  score every engine on your own voice. macOS lets only an application use its
  recogniser, so that engine is scored with `./Scripts/as-app.sh bench --models
  apple-speech`, which runs the command as the app.
- `SayingType.app`, a menu-bar app: hold right Command for half a second, speak when the
  sound says so, let go. It records, recognises, corrects and inserts at the cursor. It
  has been dictated with, and text has arrived in a native text field; that it arrives by
  paste in applications that describe nothing has not been confirmed.
- The mouse can do it too, if you switch it on: hold the left button still for three
  seconds where you want the text. When the ring by the pointer fills, the recording
  begins without waiting for you to let go, and goes on with nothing held. Let go before
  you move: a move with the button down is a drag, which may select text that the
  dictation then replaces. Click the middle button twice, or click the indicator, to type
  it; Escape throws it away. A press that moves before the ring fills is never taken for
  one, so dragging and selecting are left alone. The person who asked for it has used it
  and says it works; what a drag after the start does in each application has not been
  reported. Section 49.
- The words can show in the indicator while you are still speaking, about a quarter of a
  second behind with Qwen3-ASR and a second behind with Whisper. It is a preview: what is
  typed is recognised once, from the whole recording, after you let go. `sayingtype live
  file.wav` plays a recording to an engine at speaking speed and prints what the preview
  would have shown and when. It is off until you switch it on in the settings, because
  watching a word come out wrong takes a person out of what they are saying. Sections 26
  and 46.
- A sentence that went in gets one word, 輸入成功 or 已貼上, which rises and is gone
  inside a second. One that did not reach the cursor says so and why, and is on the
  clipboard. A key held with nothing said gets 沒有聽到內容 and is not called a failure.
  The last hundred sentences are kept: the newest twenty are under History in the menu,
  where choosing one copies it, and all of them are in the history window. They are in
  memory and end when the app quits, unless you switch on keeping them in the settings:
  then the sentences are kept on this Mac as text, the newest 20,000 or 50 MB, and are
  there after a relaunch. Sections 41, 45 and 50.
- `sayingtype words` counts what you have kept: the words you use most, names that come
  back, words that sound the same and are written differently (程式 and 城市), and what
  sounds like a dictionary term and is written otherwise, each with pieces of the
  sentences it was in. It proposes and writes nothing; you say which to add. Section 50.
- The history window lists those sentences with what the dictionary and the rules changed
  in each. When a word came out wrong you say there what it should
  have been, see what the sentence would become, and it is right from the next sentence
  on. `sayingtype teach` does the same from a terminal. Section 38.
- A settings window: which key, which microphone, which model, how much is corrected, the
  profile, the permissions, and where your own dictionary is. The microphone can be fixed
  to one device, so that putting on Bluetooth headphones does not move the recording to
  them and does not drop them into call quality. A setting's explanation is closed until
  you press the ⓘ beside its name, and then opens under it; what is wrong and wants
  doing is always in view. Section 55.
- 798 tests in 83 suites pass. Six run only where the Qwen3-ASR model is installed,
  sixteen that draw or show the interface, or ask the open applications where their
  keyboard focus is, run only when asked, and five that read the settings window as a
  screen reader is told it are skipped on a system that does not hand that over.
  Acceptance cases 001 and 002 both pass.

Not built yet:

- Polish mode. The mode exists in the type system and its stage in the pipeline is empty.

## Getting started

Requires macOS on Apple Silicon and Swift 6.4, from Xcode 27. There is no Xcode project;
everything is SwiftPM.

```bash
xcodebuild -downloadComponent MetalToolchain   # once; MLX's GPU code is compiled with it
swift build
```

Without the Metal Toolchain MLX's shaders are not compiled and the Qwen3-ASR engine cannot
run. Xcode does not install the component by itself.

If that fails with `Undefined symbols: PackageDescription.Package.__allocating_init(...)`,
the active developer directory is a Command Line Tools install with stale interface files,
which is what this project was first developed on. Select Xcode with `xcode-select`, or
reinstall the tools (`sudo rm -rf /Library/Developer/CommandLineTools && xcode-select
--install`).

Then run the pipeline on text:

```bash
swift run sayingtype correct --profile writing "我昨天讀奧德賽跟鼠疫，我覺得卡繆對荒謬的處理跟異鄉人有點不同。"
```

Or from an audio file. The sample recordings are not in the repository; the first line
makes them with the system's Mandarin voice. The first use downloads the model, 2.5 GB,
into `~/Library/Application Support/SayingType/models`; after that nothing touches the
network.

```bash
./Scripts/make-fixture-audio.sh   # once; writes the sample recordings
swift run -c release sayingtype transcribe Tests/Fixtures/audio/acceptance-001.wav
```

Build it for release. MLX is three times slower unoptimised.

To use Whisper, which downloads 1.5 GB the first time:

```bash
swift run sayingtype transcribe --model openai_whisper-large-v3-v20240930 Tests/Fixtures/audio/acceptance-001.wav
```

The recording is synthesised, and Whisper hears two names in it wrongly; the dictionary
puts both right. `--vocabulary-tokens 60` sends the recogniser some dictionary terms, at a
cost in time on every sentence; on a real voice with a large personal dictionary that cost
bought nothing, so it is off unless asked for.

## Seeing what changed

`--explain` prints the corrected text on stdout and one line per edit on stderr, naming the
layer and the rule or dictionary category responsible:

```
$ swift run sayingtype correct --profile writing --explain "我昨天讀奧德賽跟鼠疫，我覺得卡繆對荒謬的處理跟異鄉人有點不同。"
我昨天讀《奧德賽》和《鼠疫》，我覺得卡繆對「荒謬」的處理跟《異鄉人》有點不同。

  奧德賽 -> 《奧德賽》   [dictionary: books]
  跟 -> 和   [rule: conjunction.between-book-titles]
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
    match: exact      # 鼠疫 collides with 數億 / 樹葉; never match this one by sound
    note: "Camus, La Peste"
```

To add a term, append an entry to the right file, or create `dictionary/projects/<name>.yaml`
for terms that are only correct inside one project. Load order is `global.yaml`, then the
topic files, then `projects/`, and later entries win.

Your own vocabulary does not belong in a public repository: it names the people you know.
It lives in `~/Library/Application Support/SayingType/dictionary/`, in the same format, and
is loaded after everything above, so on a conflict your spelling wins. If you already keep a
list of terms and a list of corrections somewhere else, `sayingtype import-vocabulary --terms
terms.yaml --corrections corrections.yaml` converts them, and can be run again whenever they
change.

The quickest way to add to it is to say so when a word comes out wrong: 教它一個詞 in the
app's history window, or

```bash
sayingtype teach --try "我讀歐迪西跟鼠疫" 歐迪西 奧德賽
```

which prints the sentence before and after and keeps the word in `added-in-app.yaml` in
that folder. That file is the app's, is read last, and is the only one it writes; a file
you keep by hand is never touched. Its entries say `extends: true`: they add an alias to
a term and leave its category and conditions where they were declared, so the title
above is still a book to the rules.

A dictionary entry says a word is always another. For a word that is wrong only in some
company there are rules of your own, in `~/Library/Application Support/SayingType/rules/`,
in the format of `rules/`. They run after the shipped rules, whatever the profile:

```yaml
rules:
  - id: personal.see-you-tomorrow
    match: { regex: "(明天)在(見)" }
    replace: "$1再$2"
disable:
  - spacing.han-then-latin        # a shipped rule you would rather not have
enable:
  - fillers.hesitation-clause     # a shipped rule that waits to be asked for
```

Only 在 is edited, so the first rule works even where 明天 is a dictionary term.

The rule under `enable` is one of four that take something out. A sound made while
thinking is sometimes written down as `嗯，` or `哦。`; with the rule on, a clause that is
nothing but such a sound is left out, and `嗯。` said alone is kept. It is off until you
ask, here or with 去掉「嗯、呃」和重複的詞 in the settings, because `喔喔喔，我懂了` would lose its
`喔喔喔` too. The history window shows each one it left out.

The same switch asks for the other three; here and with `--enable-rule` each goes by its
own name. `fillers.hesitation-inside` takes 嗯 and 呃 out of the middle of a clause:
`做一個呃學英文的東西`. `fillers.repeated-word` writes once what was said twice while
looking for the next word: `就是就是就是`, `我我不知道`. `fillers.repeated-character` does
the same for a single character: `我會還還要` is written `我會還要`, `自自己` is written `自己`.
Both know a list of what nobody doubles on purpose, so `真的真的`, `討論討論` and `看看` stay,
and so do two words that only meet, as in `演唱會會延期`.

One more shipped rule waits to be asked for, `punctuation.final-full-stop`. Two of the
engines end whatever they are given with a full stop, so a thought said in three holds of
the key comes out as three sentences. With the rule on, the full stop at the very end of
each dictation is left off; full stops inside, question marks and exclamation marks stay.
The settings say it the positive way, 句尾加句號, a switch that is on until you change it:
**that switch off is this rule on.** On, it leaves the engine's full stop where it is and
adds none for an engine that writes none.

And a third, `numbers.spoken-digits`, or 一串數字寫成阿拉伯數字 in the settings. A code,
a year or a telephone number read out one digit at a time is written by the default
engine as Chinese numerals, `錯誤碼是二零零三三二九三九六`. With the rule on, four or more
such digits together are written as figures, `錯誤碼是2003329396`. A quantity is left as
it was heard (`二十三`, `三百五十`), so are three or fewer (`一零一`) and a decimal
(`三點一四一五九`), and so is any term in a dictionary: that is how to keep a word the
rule would otherwise write as figures.

One more is on from the start. The default engine sometimes writes an acronym one letter at
a time, `A P P`, `L L M`, and `spacing.spelled-letters` joins it. Six letters or more are
usually two acronyms, with nothing to say where the first ends, so those are left. If you
would rather not have it, put it under `disable:`.

A rule of your own can write each character of what it finds in its own way, which one
replacement cannot. `translate` stands in place of `replace`:

```yaml
rules:
  - id: personal.wide-figures
    match: { regex: "[０-９]+" }
    translate: { "０": "0", "１": "1", "２": "2" }   # and so on; a character not listed stays
```

A file you save in either folder is in force in the next sentence; the app does not
need to be opened again. One that cannot be used is left out and named, in the app's
menu and on the command line, and dictation goes on without it. That includes a
dictionary entry with a key that is not one, so `not_preceded_by` is told to you and
not passed over:

```
warning: left out your own dictionary/machines.yaml: entry 1 under "machines" (三號機)
has the key "not_preceded_by", which is not one a dictionary entry has; did you mean
"notPrecededBy"?
```

`match` is per entry, not a global threshold, and that is a measured decision. A phonetic
metric was prototyped and scored against real confusions: the worst pair we must match,
奧拉馬 against 歐拉馬, scored 0.783, while the worst pair we must not match, 異鄉人 against
一箱人, scored 0.967. The classes do not separate by any threshold, because Mandarin is
dense in homophones. So each entry declares its own policy, exact matches apply silently,
and anything less certain is shown as a suggestion rather than written into your text.

## Tests

```bash
./Scripts/test.sh                                      # everything
./Scripts/test.sh --filter DictionaryResolutionTests   # one suite
```

Use the script; it is what CI runs. Under Xcode it is plain `swift test`. It is there for
a Mac with only the Command Line Tools, where an incremental `swift test` intermittently
plans the compile without the Swift Testing macro plugin and fails with
`plugin for module 'TestingMacros' not found` even when nothing changed. There the script
passes `-plugin-path` explicitly, so every run behaves like a clean one.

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
