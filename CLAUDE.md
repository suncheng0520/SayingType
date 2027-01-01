# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project

**Name: SayingType.** You say it, it types it. Modules are `SayingTypeCore`,
`SayingTypeCommands`, `SayingTypeCLI`, `SayingTypeApp`; the command is `sayingtype`; the bundle is
`SayingType.app` with the placeholder identifier `dev.sayingtype.SayingType`, which needs
settling before anyone else builds it because TCC grants are keyed to it.

**Slogan: Speak as you think.** The user's choice on 2026-12-31, with 照著你思考的方式說話
beside it in Chinese. It stands under the title of both READMEs. `README.md` and
`README.zh-TW.md` say the same things in the same order: **change both or neither**. The
Chinese one has a paragraph to a line, because a line break between two Chinese characters
can be drawn as a space.

**Interface: SwiftUI, inside AppKit windows.** Done on 2026-12-18. What is drawn is SwiftUI
and lives in `SayingTypeInterface`: the recording indicator, the result panel and the
settings window. The windows, the menu and the app delegate are AppKit, because a panel that
must not take focus and a menu-bar item are the parts SwiftUI cannot state. The indicator
must stay in a non-activating panel, so that showing it never takes focus from the app being
typed into; `OnScreenTests` checks exactly that on the real screen when asked.

Open-source, local-first AI dictation for Apple Silicon macOS. Hold a global push-to-talk key, speak, release: audio is transcribed on-device (Qwen3-ASR on MLX, or WhisperKit), corrected deterministically, and inserted at the cursor of the frontmost app. Output is Traditional Chinese (Taiwan). Nothing leaves the machine.

**Core principle: "Don't rewrite me. Understand me."** What the user said is what gets written. The system fixes recognition errors, proper nouns, punctuation and formatting. It never changes meaning, adds content, or restyles the user's voice unless the user opted into Polish mode.

**Fixed priority: Dictionary > Rule Engine > LLM.** Deterministic layers always win over probabilistic ones. A later layer may not undo or alter what an earlier layer decided; if it does, its change is discarded.

**Licensing:** MIT, and every dependency must be MIT or Apache-2.0 compatible. Currently five: argmax-oss-swift 1.1.0 (MIT, Apache-2.0 for its vendored Hugging Face portions), swift-argument-parser 1.8.2 (Apache-2.0), Yams 5.4.0 (MIT), mlx-swift 0.33.1 (MIT; the MLX inside it carries PocketFFT under BSD 3-Clause, metal-cpp under Apache-2.0, and nlohmann json and {fmt} under MIT), and swift-numerics 1.1.1 (Apache-2.0), which mlx-swift brings and nothing here imports. The user approved mlx-swift on 2026-12-16 for the Qwen3-ASR engine. A sixth thing is bundled that is data and not a package: two of OpenCC's dictionary files (ver.1.4.2, Apache-2.0), unmodified, in `Sources/SayingTypeCore/Resources/opencc/` with its licence, which the user said to try on 2026-12-19. None of OpenCC's code is used, and a test holds the files to their SHA-256. Recorded in `THIRD-PARTY-NOTICES.md`, which reproduces the Apache-2.0 and BSD notices as those licences require. Keep the count low: this is a tool whose promise is that nothing leaves the machine, and the earlier WhisperKit 0.18.0 pin pulled in nine packages including two crypto libraries. Reference projects (Looped Whisper, Sumi, Sussurro, Psst Free, whisper.cpp, WhisperKit) are for studying architecture, UX and feature design only. Never copy or blend their code; write a clean implementation and record what was learned from each in ARCHITECTURE.md.

## Status (2027-01-01)

The text pipeline works and is tested. `sayingtype correct` and `sayingtype transcribe` both
run end to end, with either engine. The menu-bar app exists and dictates. 497 core tests in
54 suites, 116 platform tests in 9, 94 interface tests in 12, 78 Qwen3-ASR engine tests in
7 and 13 built-in engine tests in 1 pass. Six of the Qwen3-ASR tests run the real model and
are skipped on a machine that does not have it, CI included. Fifteen of the interface tests draw the screens, the menu-bar mark or the real windows, and
one platform test asks every open application where its keyboard focus is; they run only
when asked.

Built and covered by tests:

- `AnnotatedText`, segment-based text carrying provenance, with layer authority enforced by
  `replace` throwing rather than by convention
- `DictionaryResolver`, exact longest-match, idempotent, annotating canonical terms so rules
  see the same structure however the user phrased something. **Exact terms and
  sound-alikes are found in the text as given and written as one list, from the end**
  (2026-12-27). They were two passes, and the second wrote where its words had stood
  before the first changed the text's length: 鼠疫去澳德賽 came out 《鼠疫《奧德賽》德賽,
  and after a term written shorter than it was heard the edit fell past the end and
  threw, which in the app is 辨識失敗 with the sentence gone. In the code since its
  first commit, found by the session building the phone's teaching screen. Do not
  give the resolver a second pass over text an earlier pass has changed. **The app
  logged nothing when correcting threw**, so whether anybody met it cannot be told;
  it logs the kind of error now, and that the sentence is lost there is backlog 21d,
  open. `docs/measurements.md` section 58
- `ScriptNormalizer`, Simplified to Traditional, which **leaves alone what is already
  Traditional** (2026-12-19). ICU does the converting and this decides which of its
  changes to make. The text is asked which script it is in, clause by clause: Whisper
  writes Traditional and had every change made to it wrong, Qwen3-ASR writes Simplified
  and needs nearly all of them. In Traditional text only characters that exist only in
  Simplified are converted. `ConversionGuards` then stops the changes Taiwan does not
  write (沉 to 沈, 了解 to 瞭解, 公布 to 公佈, 家具 to 傢具, 挽回 to 輓回). **A guard can
  only stop a change**: where one objects, the character given stays. Do not add a guard
  for two characters that can meet across a word boundary with the other meaning (天后 in
  三天后): a guard does not know where words end, and `WordDivision` below does. On the 25
  recordings conversion now makes no wrong change with either engine;
  `docs/measurements.md` sections 22 and 31
- `PhraseTable`, OpenCC's phrases laid over ICU where the text is Simplified
  (2026-12-19, backlog 27e). ICU writes one spelling for a character where it has no
  rule for the word, and 重复 came out 重復. The table is data in the core's resources,
  read by code written here. **It is a second opinion, not an authority**, because it
  measured wrong three ways: it writes 平臺 and 傢俱, it finds its two-character
  protective entries across word boundaries (影后 in 看完电影后), and it reads a
  sentence one way (他钟 before 钟爱). So `ConversionGuards.prefersSystem` says where
  ICU's spelling stands, a phrase that changes nothing is believed only at three
  characters or more, and where another phrase over the same character agrees with ICU,
  ICU stands. Every character that comes out is the one given, ICU's, or the table's for
  a phrase it is in. **Traditional text is never looked up**, so Whisper's output is
  untouched. Everyday words wrong fell from 99 of 714 to 55, everyday sentences from 39
  of 231 to 19, none made worse; `Tests/Fixtures/script/everyday-sentences.txt` holds
  the sentences that are right and must stay right. Before believing the table about
  anything new, run it over those. The bundle is found by `PhraseTable.shippedFolder`
  and not by SwiftPM's `Bundle.module`, which stops the program when the bundle is
  missing; without it conversion is ICU's alone and the app's log says so. Section 33
- `WordDivision` and `TaiwanSpellings`, what conversion lacked (2026-12-27, backlog 27l,
  after the user asked whether the Simplified could be mended). **The model cannot be
  asked for Traditional**: told to, shown an example or given the language's name, the
  0.6B did it for one sentence of three and changed a word, and the 1.7B never. Measured
  on macOS's own Taiwanese interface text and on 252 sentences of the kind people say, 58
  of those came back wrong and 11 do, most of them with a spelling that is also Taiwan's.
  **ICU writes 啓 for 启, and 開啓 and 啓動 had been typed since the first commit**;
  `TaiwanSpellings.forms` has fifteen such. Neither source knows words, so 歌手表演 was
  typed 歌手錶演 and 太后悔 kept its 后. The system's word division now settles what the
  phrases leave open, **and is not an authority**: believing only whole words spoiled
  more than it mended, twice. **It is asked in `zh-Hans`, stated in the code, and a
  clause at a time**: in `zh_TW` it cuts Simplified words into single characters, and
  given a whole text it divides a clause by what came before it. 里 becomes 裡 after a
  word of two characters or one of `holders`, and not after a number. **Do not put a
  character names are spelled with in `holders`**, or 伊里亞德 is 伊裡亞德. A word in
  `TaiwanSpellings.words` is believed over everything, wherever it is made of whole
  words: before adding one, think of the sentence where those characters mean something
  else. A dictionary term with 里 in it is listed under both spellings. Still wrong: 下麵
  and 下面, 不准 where nothing follows, the place 后里. Nobody has dictated with it;
  `docs/measurements.md` section 67
- `RuleEngine`, YAML rules with span-aware conditions, profiles default/writing/coding/chat.
  A space goes between Chinese and an English word, in every profile (backlog 27g,
  decided by the user on 2026-12-19: 統一加). A number with no letter in it is left as
  heard, nothing is put next to punctuation, and a dictionary term is never opened.
  T恤 becomes T 恤 unless it is a dictionary term; section 35
- An acronym the engine wrote letter by letter, joined (2027-01-01, backlog 27m, at the
  user's word). Qwen3-ASR writes `A P P` and `L L M` where it writes MCP whole; Whisper
  joins them itself. `spacing.spelled-letters` joins a row of two to five single capitals,
  in every profile, with no switch. **It runs before the dictionary, and is the only rule
  that does** (`beforeDictionary: true`; `RuleEngine.prepare`, then the resolver, then
  `RuleEngine.apply`): the engine writes `Swift U I`, the dictionary knows `Swift UI`, and
  joined afterwards the term was missed and then found on a second pass. **What the
  dictionary finds in the text as it was heard stays the dictionary's**, so a term listed
  as `A P P` is still found. Do not move another rule there for convenience: a rule before
  the dictionary sees no spans, and one that asks about them is refused when the file is
  loaded. Left as heard, each because it was met: six letters or more (two acronyms, and
  nothing says where the first ends), the letter of 5G, 3C, 4K and Type C, `I I` and
  `A I think`, `C C 加加`, and letters with periods, because T.S. Eliot is written so. Two
  short acronyms in a row come out as one word. `docs/measurements.md` section 73
- A person's own rules (2026-12-19, step 7 of the second plan). Every file in
  `~/Library/Application Support/SayingType/rules/` applies after the shipped rules,
  whatever the profile, in name order, and may switch a shipped rule off by its id.
  They are for what a dictionary entry cannot say: a word that is wrong only in some
  company. `sayingtype import-vocabulary` writes one from a corrections file's
  `context_replacements`, with identifiers made from each rule's own text so that they
  survive the source being reordered. **A rule edits only the characters it changes**
  (`RuleEngine.change`): what its match and its replacement share at either end is left
  alone, so a rule written with its context, `(明天)在(見)` to `$1再$2`, works when that
  context is a dictionary term, where it used to be refused and do nothing. **A rule
  file is checked when it is loaded** (`RuleLoader.fault`): a pattern that does not
  compile, a `$3` the pattern has no group for (replaced with nothing, silently) and a
  `\1` (read as the digit) all stop the file. **A file of a person's own that cannot be
  used is left out and named, and dictation goes on** (`Pipeline.problems`,
  `PersonalFileProblem`); the app shows it in the menu and the settings and logs the
  file's name only. `docs/measurements.md` section 37
- A person's own files, read again and checked (2026-12-19, backlog 27h, 27i, 27j).
  The same forgiveness for the dictionary folder: `DictionaryLoader.loadPersonal` leaves
  out a file that cannot be used and says which, where one unclosed quotation mark used
  to lose the sentence just spoken. A problem names its folder, `dictionary/` or
  `rules/`. **A key that is not an entry's stops the file**, and so does a `match` that
  is neither `exact` nor `phonetic`: the synthesised decoder passed over
  `not_preceded_by` without a word and the entry applied everywhere, so entries are
  decoded by hand and every key is looked at. The message names the entry and offers
  the key that was meant. The whole file is left out, never one entry of it. **The app
  looks at both folders before every sentence** (`PersonalFilesStamp`: which files the
  loaders would read, their sizes and dates, 130 microseconds) and builds the pipeline
  again when they differ, so a saved file is in force in the next sentence. A file
  newly left out is said in the indicator with the first sentence that goes in. Nobody
  has edited a file and then dictated: the log says `a personal file changed; reading
  them again` when it happens. Section 42
- Two rules more that take something out (2026-12-28, at the user's word, for the phone,
  where they are to be on with no switch). `fillers.hesitation-inside` drops 嗯 or 呃 from
  inside a clause, where the speaker did not stop and the engine wrote no mark:
  做一個呃學英文的東西. `fillers.repeated-word` writes once what was said twice while
  looking for the next word: 就是就是就是, 我我我不知道, 然後，然後我們. **It is a list and
  has to stay one**: 看看, 真的真的 and 一個一個 are Chinese, and a repeated verb is left
  because 選擇選擇 may be either. The one shape that can be told is a verb said three
  times before 看: 試試試看 is 試試看 (2026-12-29), for 試 and twelve others, and never
  想 or 說, since 我想想想看 is 我想 and 想想看. **And two words can meet**: 他告訴我們，我們可以走了 is a
  sentence, and 不應該，應該先問 written once says the opposite, so a word that can end a
  longer one is looked at only where a clause begins. Before adding a word, think of that
  sentence; the ones that must stay are in `TidyingRuleTests`. Both ship `enabled: false`.
  **On the Mac the switch that was there for 嗯 asks for all three** (`Rule.fillers`), at
  the user's word the same day: 去掉「嗯、呃」和重複的詞, off until a person asks, saved
  under the key it always had. In 2.4 million characters of macOS's Taiwanese text they
  change one place, a slip of Apple's. **There are four since 2027-01-01**, at the user's
  word: `fillers.repeated-character` writes once a single character said twice, 我會還還要
  and 自自己, which the engine writes as said when the stop is short. It too is a list, and
  each character has what may stand beside it, because nearly all of them also end a word
  or begin one: 演唱會會延期, 他就就業了, 很重要要記得, and the name 達也 before 也. **Before
  adding a character, think of all three**, and run the pattern over a large text: the
  first draft was wrong in five places of 65. With a mark between nothing is joined, but
  for 然，然後 and its kind. It stands before the word rule, so that 如如果如果 is two of 如果
  when that one looks; section 73. **The user asked whether a small language model should do the tidying.** Apple's
  own was tried on the same sentences: it mends 下禮拜三，不對，下禮拜四, which no rule here
  can, changes one in five of those that were meant, and **answered a dictated question
  instead of writing it**. That is Polish mode's work, behind a guard that looks at each
  thing it takes out; not built and not decided. Nobody has dictated with either rule;
  `docs/measurements.md` section 70
- The hesitation rule, and a record of what a rule removes (2026-12-19, asked for by
  the user after section 39). Qwen3-ASR writes the sound a person makes while thinking
  as 嗯 or 哦 in a clause of its own. `fillers.hesitation-clause` drops such a clause:
  at the start, after a mark, or between a comma and a full stop, where the full stop
  stays. **It takes out something that was said, as the two above do, so it
  ships `enabled: false` and stays off until a person asks**: the setting
  去掉「嗯、呃」和重複的詞, `--enable-rule`, or `enable:` in a rule file of their own
  (`RuleSet.switchingOn`, `Pipeline.load(enabledRules:)`); their own `disable:` still
  has the last word. It never looks inside a clause (他說哦，原來如此), leaves 嗯？
  alone, and leaves an utterance that is only such sounds as it is, by
  `when: unlessWholeText:`, because 嗯。 said alone is an answer. Do not widen it to
  那個 or 就是: no rule over text can tell when those are fillers. **A removal leaves a
  run with no text and an origin** (`Segment.isRemoval`, backlog 25b): `replace` used
  to discard it, `--explain` said nothing had changed and `original` lost what was
  heard. It is nobody's neighbour, an insertion does not land on it, and a later edit
  across it takes its origin. On a synthetic hum before each of the 25 recordings,
  sentences beginning 哦， went from 23 to none and the error from 20.4% to 15.8%,
  with the recordings as made untouched. Nobody has dictated with it on;
  `docs/measurements.md` section 40
- The full stop at the end of a hold (2026-12-20, backlog 18h, built at the user's
  word). Qwen3-ASR and Whisper close whatever they are given with a full stop, so a
  thought said in three holds of the key is three sentences; the built-in recogniser
  writes none. `punctuation.final-full-stop` leaves off one full-width full stop at
  the very end and nothing else: full stops inside, ？ and ！, a run of full stops, an
  ellipsis and an English period all stay, and text that is only a full stop is left.
  **It ships `enabled: false` because it is a preference**, and is asked for as the
  hesitation rule is: the setting 句尾加句號 switched off (`AppSettings.dropsFinalFullStop`),
  `--enable-rule`, or `enable:`. **The switch is said the positive way since
  2026-12-26, at the user's word, and what is saved did not change**: it shows
  `AppSettings.endsWithFullStop`, which is `dropsFinalFullStop` turned round, so it is
  on until a person switches it off and on means the engine's own full stop is left
  where it is. Nothing is added for an engine that writes none. Its identifier begins `punctuation.`, so the history
  window counts it with the other marks and does not list it. Of 25 recordings through
  Qwen3-ASR, 24 ended in a full stop and none does with the rule, nothing else
  changed. **It does not touch a full stop at a pause inside one hold**, and whether
  that is the break the user sees has not been answered. Nobody has dictated with it
  on; `docs/measurements.md` section 44
- Digits said one by one, written as figures (2026-12-25, backlog 18k, at the user's
  word; built in another session and reviewed in this one). They read out an error
  code and got ten Chinese numerals, which is what Qwen3-ASR writes every time; Whisper
  writes figures by itself. `numbers.spoken-digits` writes a run of four or more of
  零〇一二三四五六七八九 as figures: 二零零三三二九三九六 is 2003329396 and 二零二六年
  is 2026年. **It ships `enabled: false` because it is a preference**, asked for as the
  other two are: the setting 一串數字寫成阿拉伯數字
  (`AppSettings.writesDigitsAsFigures`), `--enable-rule`, or `enable:`. Four is the
  user's choice over three, so 一零一, 九二一 and 二二八 stay as heard. **The whole
  stretch of numerals is judged or none of it**: one with 十百千萬億兆 or 兩 in it or
  touching it is a quantity or a saying (二十三, 一五一十, 三三兩兩, counting to ten)
  and nothing in it changes. A run across 點 from a number is left (三點一四一五九),
  and so is one that touches a figure already written or stands one space from it,
  which is what keeps a second pass from writing what the first left. **Quantities are
  not its work and were refused on purpose** (二十三 to 23, backlog 18l): that would
  have to understand 一百多, 萬一 and 十分. A rule was a pattern and one replacement, which
  cannot give each character a figure of its own, so the schema grew by `translate`, a
  table from one character to what it is written as, checked by `RuleLoader.fault` and
  usable from a person's own file. **What it writes that a person may not want, and
  has no guard**: counting (倒數五四三二一 is 倒數54321), a saying made of digits
  (七七八八 is 7788; a dictionary term keeps it), a list said without a pause, and a
  number said in groups if the engine writes the pauses. Each guard would refuse a
  code that looks the same. Of 25 recordings and 212 everyday sentences it changes
  none, because none has such a run; where it writes was seen on fifteen sentences in
  a synthetic voice. Nobody has dictated with it on; `docs/measurements.md` section
  53, numbered past the two the `ios` branch holds
- `Pipeline`, script then dictionary then rules, with modes raw/correct/polish
- `TranscriptionEngine` and `WhisperKitEngine`. The engine itself has no tests, because it
  cannot run without a model; what it decides is in `docs/measurements.md` section 24. Its
  default model is OpenAI's large-v3-turbo (`openai_whisper-large-v3-v20240930`, 1.5 GB),
  chosen on a real voice. It was the app's default engine until 2026-12-19 and is now the
  second. Each engine states how much vocabulary it wants in its prompt
  (`vocabularyTokenBudget`); WhisperKit's is none, because terms cost time on every sentence
  and bought nothing measurable. It sends one style sentence instead, which is what makes
  the model punctuate. Silence returns nothing, by a first-token gate set per model
- `Qwen3ASREngine`, the default engine: Qwen3-ASR 1.7B (8-bit, 2.5 GB) on MLX, written in
  this repository against mlx-swift's array operations and not wrapped. Tokenizer, log-mel
  features, audio encoder, language model, and a download from a pinned commit checked by
  SHA-256 are all in the target. On the 25 bench recordings it is as accurate as
  Whisper's large-v3-turbo (16.4% against 15.8%, not a real difference) and answers in
  0.23 s against 0.87 s, and it keeps its text and punctuation across a pause, where
  Whisper does not (section 34). **It is the default since 2026-12-19, by the user's
  decision** after dictating with it: in the app until a person chooses otherwise, and
  for `transcribe`, `live` and `bench` when no model is named. What was wanted first and
  is still missing: a second voice, and a first run that shows its 2.5 GB arriving. The
  settings window says a first download is under way; nothing shows how far it has got
  (backlog 12). Whisper is `--model openai_whisper-large-v3-v20240930`, or in the
  settings, which remember the choice. It sends no vocabulary by default,
  because terms measured as no help and, with the language forced, the model recited them
  over silence. Silence is detected by letting the model name the language itself: it
  writes `None`. Recordings over a minute are cut at quiet moments by `AudioSplitting`,
  which is in the core. **The mark at a cut is not the piece's own** (2026-12-31, backlog
  18f): the model closes every piece with a full stop and half the cuts are inside a
  sentence, so `LongRecording`, also in the core, has it read 8 s before the cut and 6 s
  after once more and takes the mark from there, a comma where the place cannot be found,
  and **never a word**. Thirteen full stops inside a sentence in twelve recordings of two
  minutes became none, for half a second a cut. Do not raise the minute instead: past it
  the model writes what nobody said. **A test recording must not say one sentence over and
  over**, or the model finishes the half that is left. Whisper cuts by itself and is
  untouched; the phone's engine is not timed with it. Section 72. Its correctness
  standard is agreement with mlx-audio's Python, stage by stage, down to identical output
  tokens; `docs/measurements.md` section 25.
  Build it for release: unoptimised MLX is three times slower
- `AppleSpeechEngine`, the system's recogniser, the third engine: no download, on-device
  or not at all. **It answers in pieces and its final result is the last piece alone**
  (2026-12-20). It divides what it hears where the speaker stops, reports each piece
  when it has done with it, and marks only the last final; the engine took the final
  result for the answer, and a dictation with a pause in it came out as its last
  sentence, 17 characters of 91. The person using the app reported it as nothing
  recognised past fifteen seconds. `SpokenPieces` keeps every piece: one that begins
  before the one before it had ended takes its place, which is the repeat the
  recogniser sends when a recording ends in silence; a comma goes between two pieces,
  never a full stop, because a pause is not the end of a sentence. On the 25 recordings
  it is the quickest engine and the least accurate: 21.5% of characters wrong at 0.15 s,
  against Qwen3-ASR's 15.4% at 0.24 s, most of the difference in English words and
  figures. **It never writes a full stop**, where Qwen3-ASR ends every sentence and
  every hold of the key with one; that is what the person saw as breaking sentences
  less badly, and whether a full stop at the end of a hold should be optional is
  backlog 18h, not decided. Its log line is `recognised in 3 pieces, 105 characters`.
  Not yet dictated with since it was mended; `docs/measurements.md` section 43
- Commands run as the app (2026-12-20, backlog 27c). macOS gives speech recognition to
  an application and kills a bare executable that asks, so the built-in engine could
  not be measured. The commands are a library, `SayingTypeCommands`; `sayingtype` runs
  all of them, and the app started with `--command` runs three and ends, with no menu,
  key or microphone: `./Scripts/as-app.sh bench --models apple-speech`. **Only `bench`,
  `transcribe` and `live` are in `FileCommands`, and no command that listens may be
  added**: the app holds the microphone, and a listening command run this way would
  lend it to whatever program started the app. Paths must be absolute, and the script
  always exits 0, because `open` does not pass on how the program ended. **The
  command-line entry point is a type with `@main`, not a `main.swift`**, where
  `await SayingType.main()` resolves to the synchronous `main` and refuses every
  asynchronous command
- `LivePreview`, the words in the indicator while the person is still speaking (step 3 of
  the plan, second half, 2026-12-18). It asks the engine again and again for the text of
  everything recorded so far; past ten seconds the beginning is settled at a quiet moment
  and only the rest is decoded again. **It is a preview and must stay one**: what is typed
  is still one recognition of the whole recording after release, so the preview cannot make
  dictation worse. It lives in the core, with no AppKit, and is tested with a scripted
  engine. An engine opts in with `previewsWhileSpeaking`, which promises it is quick and
  that it stops when its task is cancelled; Qwen3-ASR (0.2 s behind) and WhisperKit (1 s
  behind) do, the built-in recogniser does not. The preview goes through the same pipeline
  as the final text, and drops the full stop an engine puts on an unfinished sentence.
  `sayingtype live file.wav` plays a recording at speaking speed and prints what the
  preview showed and when: run it after any change here, it is the only end-to-end check
  short of a person. The setting is 說話時顯示文字, **off until a person asks for it
  since 2026-12-20, by the user's word**: they said twice that a wrong character going
  past took them out of what they were saying and made them want to say the word
  again. Nothing else about the preview changed. `docs/measurements.md` sections 26
  and 46.
  **The mark where a settled piece ends is not the piece's own** (2026-12-19). An engine
  closes whatever it is given with a full stop, the quiet moment is where a person stops
  to think, and the preview showed a full stop at every pause. It is taken from the
  attempt before, which heard past that point: comma, full stop or nothing, and a comma
  when the place cannot be found. `PieceEnding` does that, for this and for what is typed
  after a recording over a minute, which had the same fault until 2026-12-31. Measuring it
  showed one that is open: Whisper drops text and punctuation across pauses, which
  Qwen3-ASR does not (backlog 18e). Section 34
- `DictationHistory`, the last hundred results, twenty of them in the menu under 歷史記錄,
  where choosing one copies it, and all of them in the history window below. Each keeps
  what the engine wrote and the annotated result. In memory, and gone when the app quits unless a person has asked for it to be kept (see below): writing dictated text to disk
  is a setting to be asked for, not a default. It is where a sentence is fetched from when
  it did not reach the cursor, and it is why so little need be shown when one did
- What a sentence gets when it ends (2026-12-19, at the user's request, as the brief
  panel of 2026-12-18 was). **A sentence that went in gets one word in the indicator and
  no panel**: 輸入成功 for a write that was read back, 已貼上 for a paste, which is still
  not called a success because it is not seen to arrive. It stays 0.8 s
  (`ResultPanel.noticeStay`) and rises as it fades (`FloatingPanel.leave`). A sentence
  that did not reach the cursor gets the result panel's short form whatever the
  setting: 輸入失敗，可到歷史記錄找回, the reason, and the button to the settings only
  when a permission is what is missing. The whole panel, with the sentence and its
  buttons, is for whoever asks for the last sentence from the menu.
  `ResultPanel.Outcome.ending` is that decision, tested as a value. **A panel that is
  leaving is taken off the screen by the clock, and one shown again on its way out
  replaces the animation with one that takes no time**, or a key pressed straight
  after a sentence finds it faded and risen; `OnScreenTests` holds both on the real
  screen. The indicator is not hidden in `finish`'s `defer` any more: it hid the notice
  辨識失敗 in the moment it was shown, and nobody ever saw it. Not yet dictated with;
  `docs/measurements.md` section 41
- Nothing heard is not a failure (2026-12-20, backlog 21b, at the user's word). Every
  engine says it heard nothing by throwing `TranscriptionError.emptyResult`, and the
  controller called that 辨識失敗 like any other error. It is caught by itself now and
  the indicator says 沒有聽到內容 for 1.5 s (`Ending.remark`, `ResultPanel.remarkStay`),
  whatever the setting. **It is not kept**: 顯示上一句的結果 goes on showing the last
  sentence there was, and the history has no entry. The panel with a reason is only
  for a recording with no signal in it at all (`ResultPanel.Silence`), a loudest
  sample under 0.001: no permission, a muted device or the wrong one. That reason
  existed before and was never reached. The level was 0.004 and a quiet room through
  one display's microphone measured 0.0043, so do not raise it without measuring.
  The log says `nothing was heard in 2.1 s, peak 0.0051`, which is where to look
  when somebody spoke and was told this. Not yet tried with a key; section 45
- The indicator can be seen through and moved (2026-12-20, backlog 21c, at the user's
  word; built in another session and reviewed in this one). It is dragged with the
  mouse and stands there from then on, kept as `PanelPlace`: the middle of its bottom
  edge as a share of the free part of the screen, because it has two sizes and appears
  on whichever screen the pointer is on. The settings have a slider for how much shows
  through, none to 60% and 30% until changed, 放回原位, and 顯示指示器, which shows it
  for six seconds to be moved. **Only the background fades**
  (`FloatingPanel.transparency`): fading the whole window took the words with it. So
  the masked effect view now stands beside the hosting view inside a plain content
  view, where AppKit promises the shadow only for a mask on the content view itself.
  **The on-screen corners test is the one thing that holds the panel's shape; look at
  its photographs after touching `FloatingPanel`.** **The indicator has had no shadow
  since 2026-12-22** (`FloatingPanel(hasShadow:)`): the user asked why it had a black
  edge, and that was the system's shadow, which is darkest where it meets the window
  and reads as a line round a background that shows through. The corners test now
  holds that nothing is drawn outside the rounded corners or under the edge. The
  result panel keeps its shadow, and only its photographs hold that. The indicator takes the mouse now,
  and a click on it no longer reaches what is underneath. **A press on it during a
  hold is not a shortcut** (`ModifierHoldPolicy.mouseDown(onIndicator:)`): any other
  click still cancels the recording, and this one did until the review, which would
  have cost the sentence of whoever dragged it while speaking. The monitor reads where
  a mouse-down fell for that one question and for nothing else. The indicator has no
  system animation (`animationBehavior = .none`): the system's held a hidden panel for
  0.28 s, and one shown again in that time was not seen until it ended, so a notice
  that does not rise now goes at once. With Reduce Transparency on nothing shows
  through. The user moved it on 2026-12-20 and found it good; whether they dragged it
  during a hold, with the sentence still going in, they did not say. The event tap
  that joins a press to the policy has no test; `docs/measurements.md` section 47
- A recording has a limit a person chooses, and says when it is reached (2026-12-20,
  backlog 18j, at the user's word; built in another session and reviewed in this one).
  It was two minutes with nothing said: the recording ended with the key still down,
  what had been said was typed, and what was said after that was kept nowhere. The
  user ran into it at 124 s. The setting 一次最多錄多久 offers 2 to 5 minutes
  (`RecordingLimit`, `AppSettings.recordingMinutes`), 2 until changed, counted from
  when the microphone is listening. With 15 s left the cue sounds twice and the
  indicator counts down; at the limit there is a different sound and 已到 N 分鐘上限,
  and once the sentence has gone in a line says that what was said afterwards was not
  recorded, whatever the setting for notices. **A second recording is never begun by
  itself**: the person lets go and presses again. **The two limit sounds play even
  with the start cue switched off**, the builder's choice, said in the settings and
  not yet confirmed by the user. Five minutes is the most offered because it is the
  most that was run: by the builder's measurements a 300 s generated recording lost
  and repeated nothing through all three engines, Qwen3-ASR in 11 s at the 4.2 GB it
  takes for two minutes. A recording that long is cut at quiet moments at least four
  times. **`DictionaryResolver` works out a
  text's syllables once** (`PhoneticMatcher.Sound`) where it did so again for every
  entry, which was most of what correcting a long dictation cost on the main thread:
  1.41 s for 1,200 characters, 0.29 s now, with the same answers in 258 comparisons.
  Nobody has recorded to the limit or heard the sounds; section 48
- Dictating with the mouse, hands free (2026-12-22, backlog 17b, at the user's word;
  built in another session and reviewed in this one). Holding a key while speaking was
  what the user found stiff, and they wanted the hand already on the mouse to do it all.
  The setting 也可以用滑鼠開始聽寫 is **off until a person asks, because it means
  watching every press of the mouse**, and it stands beside the key, which is as it
  was. The left button held still for 3 s (2 to 5 offered) begins: nothing is shown for
  0.8 s, then a ring fills by the pointer, and **when it is full the recording begins,
  with the button still down** (changed later the same day, at the user's word: it
  waited for the release, and they held on and nothing began). The sound is the key's,
  played when the microphone listens, and the recording goes on with nothing held.
  Letting go afterwards changes nothing; it reaches the application, which puts its
  cursor where the press was. **After the start a move does not end the recording, and
  with the button still down it is a drag to the application, which selects, and the
  dictation is typed over the selection. Nothing prevents that: the left button is
  never withheld.** The user was told to let go before moving, and accepted it. A press
  held still past the threshold and then dragged, a scroll thumb or a title bar, begins
  a recording that goes on; Escape discards it. A recording that cannot begin at the
  threshold is not begun later in that press. It works anywhere but the
  app's own windows, the menu bar and the Dock, because half the applications dictated
  into name no input box. **Before the ring is full, movement ends the gesture for the
  rest of that press** (`MouseHoldPolicy`): the count does not begin again when the pointer stops, or a
  file held over a folder, a window held at a screen edge and a selection drawn out and
  held would each begin one. A key, a modifier, another button, the wheel and the second
  click of a double click end it too. Two clicks of the middle button end the recording
  and type it, and so does a click on the indicator, the way for a mouse with no middle
  button; Escape discards. Right Command held, or the chord, ends and types as well. **A
  click elsewhere does nothing, where a click during a hold of the key cancels.** The
  user chose the middle button over holding the right one, which opens a menu that
  would meet the text. **`MiddleButtonGate` is the one tap here that withholds events;
  every other only listens. Do not widen what it withholds**: the middle button alone,
  only while a hands-free recording runs, on a thread of its own, and it lets
  everything through when the app has not answered for 2 s, past its deadline, when
  the system switches it off, or when it cannot be made, in which case the clicks are
  counted by the listening tap and reach the application too. `MouseHoldMonitor` reads
  which button, whether a modifier is held, the click count and where the pointer is
  during a left press; never a key's code, and the log never has a position. One sound
  at the start, not two, and none while the last sentence is still being recognised.
  **Its indicator is short**: the level, the clock and a stop symbol, 164 points, where
  the line that spelled out every way to end it was 440 and the user called it ugly the
  day it was made. The whole indicator takes the click; the other ways are said in the
  settings. In the last 15 s the clock gives way to 還剩 N 秒. `setStatus` never narrows
  the panel, in any recording. **What discards a recording is logged** (Escape, a key
  or a click during a hold, a change of model or trigger), which nothing said before,
  and the gate says how many presses it saw. The user
  tried it on 2026-12-22 and said it works: the log has five recordings begun with the
  mouse, listening within 17 ms of the release, one ended on the indicator and three by
  two clicks of the middle button, all typed, and no line that the gate let the button
  through. **What the application under the pointer did with those clicks the log
  cannot see**, and no drag has been reported on. That was with the release beginning
  it. Beginning at the threshold they tried that evening and the next morning and said
  it works: six such recordings in the log, listening within 25 ms, four typed and two
  short ones with nothing heard. **What a drag after the start does in an application,
  and whether Command-Z there brings back what was typed over, nobody has reported.**
  The test runner cannot make either
  tap and nothing here presses a button; `docs/measurements.md` section 49
- Sentences kept on disk, and counted (2026-12-22, backlog 13k, at the user's word;
  built in another session and reviewed in this one). The user asked whether the
  history could retrain the model on how they speak. It cannot: no audio is kept, and
  it would take hours of sound with its right text. What they agreed to is counting
  what they say, so that dictionary entries and rules are proposed and they only say
  yes. The setting 在這台 Mac 上保留聽寫的句子 is **off until a person asks, and
  `HistoryKeeper` is the one place that asks it before anything is written**; a test
  holds that with it off not even the folder exists. `HistoryStore` appends lines of
  JSON to `history/history.jsonl` beside the person's dictionary, folder and file
  readable by their owner alone: what was typed, what the engine wrote, every edit,
  the engine, mode and profile. **No audio, and not the application it was typed
  into.** The newest 20,000 sentences or 50 MB, whichever is less: a sentence of 31
  characters is 2.4 KB with its edits. A line that cannot be read costs that sentence;
  a file that cannot be read is named, and dictation goes on. With it on, the newest
  hundred are in the history again after a relaunch. The settings say how much is kept
  and delete all of it; 清除歷史記錄 in the menu only empties the list. `sayingtype
  words` reads the file and prints (`UsageReport`, in the core): the words used most,
  runs that recur and are no word to the system, words that sound the same and are
  written differently with pieces of their sentences, runs that sound like a
  dictionary term, and what the dictionary and rules change most. **It writes nothing
  and changes nothing**: a person reads it and decides. **When this session runs it on
  a real history, what it prints leaves the machine by way of the conversation**, so
  the user is asked each time, or runs it themselves. Keeping is switched on on the
  user's Mac: the log at a launch on 2026-12-27 says `put back 26 of 26 kept
  sentences`. The report has never seen that history or any real one;
  `docs/measurements.md` section 50
- The history window and teaching a word (2026-12-19, step 8 of the second plan).
  `HistoryWindow` in the interface target, an ordinary window that takes the keyboard,
  opened from the top of the menu's history. Each sentence shows what the dictionary and
  the rules decided (`ChangeSummary`); conversion, punctuation and spacing are counted on
  one line, because a Simplified sentence has a dozen of those. 教它一個詞 takes what was
  written and what was meant, says what that sentence would become, and keeps the lesson
  in `added-in-app.yaml` in the person's own dictionary folder (`TaughtTerms`), after
  which the app reads its dictionary again by itself. **That file is the only one the app
  writes; a hand-kept file is never rewritten.** The loader reads it last by name. Its
  entries say `extends: true`, which adds aliases to a term declared elsewhere and
  leaves its category and conditions there; declaring the term again would replace it.
  **A lesson is checked against the dictionary first** (`TaughtTerms.lesson`): the word
  meant takes the dictionary's spelling when it has one, and what was written may not be
  how the dictionary writes a term, or a second pass would change what the first wrote.
  One character is refused; that is a rule's work. `sayingtype teach` is the same from
  the command line and is how to check the whole path without a mouse. **An edit's
  original is divided with it when it was character for character**
  (`AnnotatedText.replace`): conversion marks runs with no regard for words, the
  dictionary takes a word from the middle, and `--explain` used to print 读奥 to 讀 and
  德赛 to 《奧德賽》. Text a rule removes is listed as （去掉）. Nobody
  has clicked the window's buttons yet; `docs/measurements.md` section 38
- `ContextEngine`, choosing which dictionary terms are worth decoder prompt tokens, and the
  style example
- `ModelStore`: models live in `~/Library/Application Support/SayingType/models`, and one
  that is already there is loaded without contacting the network
- `sayingtype bench-record` and `sayingtype bench`, which score engines on a person's own
  recordings. Run `bench` after any change to the engine; it is the only test the engine has
- `PhoneticMatcher` and `Pinyin`, pronunciation matching behind per-entry opt-in and four
  further guards, producing a suggestion rather than an edit whenever any guard fails
- `SayingType.app`, a menu-bar app with push-to-talk wired end to end: the
  trigger, `AVAudioEngine` capture resampled to 16 kHz, recognition, the text pipeline, and
  insertion at the cursor with a pasteboard fallback. The default trigger is right Command
  held alone for 0.5 s and released to finish (`ModifierHoldPolicy`, `ModifierHoldMonitor`,
  a listen-only event tap); the Carbon chords remain in the settings as toggles. It builds,
  runs and stays resident.
  The user has held the key and recorded with it, and the same capture code made the 25
  bench recordings. On 2026-12-19 they reported that in some windows the text did not
  arrive; see `TextInserter` below. Whether it arrives there now has not been confirmed
- `TextInserter`, which writes into the focused field when it will take a write and pastes
  everywhere else (2026-12-19). **The paste does not wait to be told where the cursor
  is.** It used to, and every Electron application, which names no focused element until
  a screen reader asks, got no paste at all: of twenty applications open, eight named
  none. The only reason to refuse is a password: a field that says it is secure, or the
  system's secure input being on with no field that says it is ordinary text.
  `TextInserter.plan` is that decision, tested as a value. A paste is not seen to arrive,
  so it is called 已貼上, and only a write that was read back is called 輸入成功. Every
  insertion is logged with its method, the application and the element's role, never the
  text. No paste has been sent from a test: nothing here presses keys in the session of
  the person at the machine; `docs/measurements.md` section 29
- `AudioRecorder`, which is the recording, and `MicrophoneRun`, which is one
  `AVAudioEngine` on one device. They are separate so that what a recording does when its
  device goes away is tested with a scripted device, no microphone needed. A new engine for
  every recording, no format asked of it, a failed start tried once more at once, and a
  device that changes mid-recording followed, keeping what was heard. All of it from one
  report on 2026-12-18: with Bluetooth headphones as the input, starting them changed
  their format, the engine refused, and the app called that a failed engine for good. **A
  recording that will not start is said and forgotten; only a model that will not load
  sets `.failed`.** Not re-run with headphones since; `docs/measurements.md` section 27.
  The app does not call `start` and `stop`, which wait for the device, half a second for
  a display's microphone. It calls `begin` and `finish` (2026-12-19), which do the same
  on the recorder's own queue in the order asked and say when they are done, so the
  indicator is on screen at once, with grey bars and 麥克風啟動中… until the microphone
  answers. **Nothing that waits for a device runs on the main thread.** Section 29
- The microphone is opened when the key goes down, and a sound says when to speak
  (backlog 18d, decided by the user on 2026-12-19). `ModifierHoldPolicy` says `prepare`
  when right Command goes down alone and `abandon` when the press was a tap or a
  shortcut; the controller opens the microphone on the first, closes it on the second,
  and shows nothing for either. By the time the hold is understood the microphone is
  listening. **Nothing heard before the hold is certain is kept** (`discardCaptured`),
  and a Bluetooth microphone or a phone's is never opened early. `CueSound` plays the
  shortest system sound at the moment listening begins. **It is left in the recording,
  and listening does not wait for it to pass**: it reaches the microphone a quarter of a
  second after it is asked for, and it changed nothing either engine wrote. The audio
  system is woken at launch (`warmUp`), because the first question a process asks it
  took 2.8 s and the first recording used to wait for that. Both are settings, on by
  default. Tried with a key on 2026-12-19: three dictations, each `listening 0 ms after
  the key was understood` in the log. `docs/measurements.md` section 30
- A microphone that stays put (`InputDevices`, `MicrophoneChoice`, `DeviceRun`,
  2026-12-18). The settings offer every input device; the choice is kept by its Core Audio
  UID and the default is to follow the system. A chosen device is read straight from Core
  Audio with an IOProc and no `AVAudioEngine`, so the system's default devices are never
  touched and Bluetooth headphones stay in their music mode: this, and not the retry, is the
  real answer to the 19-second failure. It opens in 0.47 s, against 0.6 s or more through
  the engine. A chosen device that is not connected falls back to the system's and is used
  again when it returns. The user's is set to their display's microphone
- `SayingTypeInterface`, what a person sees (step 4 of the plan, 2026-12-18). `AppSettings`
  is the one place a choice is kept and saved, and it tells the controller what changed;
  `DictationStatus` is what the controller is doing, for views to read. The menu is short
  now: warnings, how to dictate, 歷史記錄, the last result, Correct Clipboard, 設定…. All
  that is chosen once and left is in the settings window, which also opens when the app is
  opened a second time. Polish is not offered there, because it is not built. **Every
  explanation in the settings is closed until its ⓘ is pressed** (2026-12-26, at the
  user's word: too many words, and things were hard to find). The mark stands after the
  setting's name and opens the explanation under it; which are open is in
  `SettingsNotes`, saved nowhere, and emptied each time the window opens. **A warning is
  not an explanation and is always in view**: a permission waited for, a chosen
  microphone that is not connected, a history file that cannot be read, a preview
  switched on with a model too slow for it. Put a new setting's words behind a mark, and
  a thing the person must be told in a warning. The mark is outside the switch, because
  a disabled switch disables what is in its label and 原樣 is when a rule's explanation
  is wanted. `SettingsTreeTests` reads the window as a screen reader is told it, from a
  view in a window that is never shown, and presses the marks by the method a screen
  reader's press ends in; how it gets the tree is not documented to work, and it is
  skipped where nothing is handed over. Nobody has pressed a mark with a mouse, and
  VoiceOver and Tab have not been tried; section 55. **A panel is
  sized by asking SwiftUI (`NSHostingController.sizeThatFits`), never from the hosting
  view's `fittingSize`**, which answered zero in the real window while every drawing of it
  looked right. `SAYINGTYPE_SNAPSHOTS=folder` draws every screen to PNG, which is how to
  look at an interface change without a person; `SAYINGTYPE_ONSCREEN=1` puts the real
  panels on the real screen and checks where they went and that nothing lost focus, and
  with both set it photographs them over a white page of its own, which needs no Screen
  Recording permission. **Look at those photographs after any change to a panel**: two
  faults so far showed only in the real window. The user saw it on 2026-12-19 and reported
  white corners. **A panel's shape is a mask image on its background
  (`NSVisualEffectView.maskImage`), never a corner radius on a layer**, which leaves the
  window a rectangle to the system and its corners without their shadow once it has
  changed size. And the room for the words in the indicator is a stated height, because
  the panel is sized once, before there are any words, and empty text asked for 22 points
  less than one word did; `docs/measurements.md` sections 28 and 29
- The logo, and the Mac app's icon made from it (2026-12-27, at the user's word:
  「logo 套用所有應用」, with the pack they had made). `branding/` holds the pack as it
  came, less its Android part, which has no app, and its iOS icon set, which belongs
  to the phone's project on the `ios` branch: the vector originals, their renderings
  and the designer's `README.txt`. **Nothing in `branding/` is redrawn or recoloured
  here; a change to the logo is a new pack from the user.** The logo's rounded square
  fills its canvas, which is right for a phone, where the system cuts the shape; a Mac
  draws an icon as given, and every other icon leaves a margin. So
  `Scripts/make-mac-icon.swift` draws the body at 824 of 1024 with a soft shadow, once,
  into `branding/mac/AppIcon-1024.png`, which is kept; run it again when the logo
  changes. `make-app.sh` makes the ten sizes from that with `sips` and `iconutil`,
  which come with macOS, and stops if the master is missing. The app has no Dock icon:
  this is what Finder, the privacy lists in System Settings and the permission prompts
  show. Drawn as the system gives it (`NSWorkspace.icon(forFile:)`) beside Notes and
  Calculator, it is their size and shape, with no plate behind it, down to 16 points.
  **The menu-bar item is the logo's mark**, where it was the character 聽 (the same
  day, at the user's word: 「選單列的聽字換成標誌」). `MenuBarMark`, in the interface
  target, draws the six strokes of `branding/Logo/Mark-White.svg` as a template, 18
  points high, so the system colours it for a light bar or a dark one. **The strokes in
  the code are that file's path data word for word, and a test holds them to the
  file**: a new logo changes those six lines. They are drawn and not loaded from the
  bundle, because the item is the app's only door; if they cannot be read the item
  falls back to 聽. A command the logo does not use today is refused, not guessed at.
  With a permission missing, ⚠ stands beside the mark, as it stood beside the
  character. `SAYINGTYPE_SNAPSHOTS=folder ./Scripts/test.sh --filter MenuBarMarkTests`
  draws it at 16 and 18 points on a light bar and a dark one beside two of the
  system's symbols, which is how 18 was chosen: at 16 its strokes were thinner than
  its neighbours'. **Nothing here can photograph the real menu bar**, and nobody has
  said how the mark looks there, or the icon in Finder or in System Settings

Acceptance case 001 passes from text, and from its synthesised audio with either engine
and no vocabulary sent (run on 2026-12-19; Whisper mishears two names in it and the
dictionary puts both right). Case 002, whose input is the literal output of a real
recognition run, passes too.

Not built: Polish mode.

Untested rather than unbuilt: everything that needs a key press or a focused text field.
`afplay` could not play a system sound from this execution context, so the hold-and-speak
path has to be checked by hand. The microphone does open from here as of 2026-12-18, so the
recorder alone can be tried. When the app misbehaves, read what it wrote first:
`/usr/bin/log show --last 30m --predicate 'subsystem == "dev.sayingtype.SayingType"'`
has every recording's start time and device format, every insertion's method, application
and element role, and every failure, never any words. `CODESIGN_IDENTITY="Dictation Dev" ./Scripts/make-app.sh`
then `open build/SayingType.app`, hold right Command until the indicator appears, speak, and
let go.

Phase-1 deliverables: `PRODUCT.md`, `ARCHITECTURE.md`, `ROADMAP.md`, `AGENTS.md`,
`docs/backlog.md`, the repository layout, the app skeleton, the WhisperKit proof of concept,
the dictionary resolver and the first tests are all in place. Filing the backlog as GitHub
issues needs a remote and the user's go-ahead.

`AGENTS.md` holds the rules for any coding agent working here. Read it.

## Dev environment (verified 2026-12-16)

- macOS 27.4 on 2026-12-27, and 27.3 when the rest of this was verified; arm64. Xcode 27.3 from the App Store is the active developer directory (`xcode-select -p`), with Swift 6.4.4. `swift build`, `swift test`, `swift format` and `xcodebuild` all work with no environment set.
- The build is SwiftPM-only by choice now rather than by necessity. Do not add `.xcodeproj` or `.xcworkspace` files.
- **There is no toolchain workaround any more.** Until 2026-12-16 this machine had only the Command Line Tools, whose stale Swift 5.10 `*.private.swiftinterface` files broke SwiftPM, and every `swift` command needed `SWIFTPM_CUSTOM_LIBS_DIR` from `Scripts/env.sh`. That file, `Scripts/bootstrap-toolchain.sh` and the mirror in `~/.local/swiftpm-fix` are deleted. If `Undefined symbols: PackageDescription.Package.__allocating_init(...)` or `no such module 'PackagePlugin'` ever comes back, the active developer directory has returned to the Command Line Tools: check `xcode-select -p` before anything else. `docs/measurements.md` sections 1 and 23 have the history.
- After Xcode is installed or updated, every developer tool stops until its licence is accepted, `git` included, with `You have not agreed to the Xcode license agreements`. The fix is `sudo xcodebuild -license accept`, which needs the user's password, so ask them.
- `@State`, `#Preview` and `@Entry` compile. They did not under the Command Line Tools, which ship no `SwiftUIMacros` plugin.
- CI selects Xcode 27.2 on the `xcode-27` runner, one point release behind this machine.
- **MLX needs Xcode's Metal Toolchain**, a component Xcode does not install by itself:
  `xcodebuild -downloadComponent MetalToolchain`, once. Installed here on 2026-12-16. With
  it, plain `swift build` compiles MLX's shaders into `mlx-swift_Cmlx.bundle` beside the
  binary, and `Scripts/make-app.sh` copies that bundle into the app's Resources and stops if
  it is missing. It does the same with `SayingType_SayingTypeCore.bundle`, the phrase table. `xcrun metal --version` failing is how to tell the component is absent;
  `metal` itself is always on the path as a stub. CI installs it when the image lacks it,
  which no CI run has exercised yet.
- `Scripts/make-app.sh` builds for release by default now (`--debug` for the other), because
  of MLX's speed unoptimised.
- Sign local dev builds with a stable self-signed certificate, not ad-hoc (`-`). Accessibility and Microphone grants are keyed to the signing identity and are silently lost on every rebuild when ad-hoc signed.
- `swift-format` ships with the toolchain, so linting needs no dependency. `./Scripts/lint.sh` checks, `--fix` rewrites. `Package.swift` is excluded on purpose: the formatter hoists the import above the tools-version comment, which SwiftPM requires to be the first line.
- Installed: Xcode 27.3, Homebrew, `git`, `gh` (authenticated, for the issue backlog), `ollama` (future Polish mode). Not installed: xcodegen, tuist, swiftlint, opencc.
- The directory name contains spaces, so `Package.swift` must set `name:` explicitly and every shell command must quote paths.

## Commands (target layout; confirm names when the package lands)

```bash
swift build                                       # all targets
./Scripts/test.sh                                 # all tests; this is what CI runs
./Scripts/test.sh --filter DictionaryResolutionTests   # one suite, by its Swift type name
./Scripts/test.sh --filter idempotent                   # one test, by its function name
./Scripts/make-fixture-audio.sh                   # regenerate the synthesised audio fixtures
swift run sayingtype correct --profile writing "raw text"   # text pipeline, no audio
swift run -c release sayingtype transcribe path/to/audio.wav   # full pipeline from a file, Qwen3-ASR
swift run sayingtype transcribe --model openai_whisper-large-v3-v20240930 path/to/audio.wav   # Whisper
swift run -c release sayingtype live path/to/audio.wav         # the preview, timed
swift run sayingtype import-vocabulary --terms a.yaml --corrections b.yaml   # personal dictionary and rules
swift run sayingtype teach --dry-run --try "一句話" 寫錯的 應該是             # teach a word; without --dry-run it is kept
swift run -c release sayingtype words                                        # what is said most and what sounds alike, from kept sentences
swift run sayingtype correct --no-user-dictionary --no-user-rules "text"     # shipped files only
swift run sayingtype correct --enable-rule fillers.hesitation-clause --explain "嗯，text"   # a rule that waits to be asked for
swift run sayingtype correct --enable-rule fillers.repeated-character "我會還還要再試"       # a stutter, written once
swift run sayingtype correct --enable-rule punctuation.final-full-stop "text。"             # and the other one
swift run sayingtype correct --enable-rule numbers.spoken-digits "錯誤碼是二零零三"         # and the third
swift run sayingtype bench-record                           # record yourself reading sentences
swift run sayingtype bench --details                        # compare engines on those recordings
./Scripts/as-app.sh bench --models apple-speech,qwen3-asr   # the same as the app, which the built-in engine needs
./Scripts/as-app.sh transcribe --model apple-speech /absolute/path/audio.wav
SAYINGTYPE_SNAPSHOTS=/tmp/ui ./Scripts/test.sh --filter SnapshotTests   # draw every screen to PNG
SAYINGTYPE_ONSCREEN=1 ./Scripts/test.sh --filter OnScreenTests           # the real panels, for a second
SAYINGTYPE_ONSCREEN=1 SAYINGTYPE_SNAPSHOTS=/tmp/ui ./Scripts/test.sh --filter OnScreenTests   # and photographed
SAYINGTYPE_FOCUS=1 ./Scripts/test.sh --filter TextInserterTests          # where each open app says its cursor is
```

Use `./Scripts/test.sh`. Under Xcode it is plain `swift test`, and it is what CI runs. It
exists because of the Command Line Tools, where an incremental `swift test` intermittently
planned the compile without the Swift Testing macro plugin and failed with `plugin for module
'TestingMacros' not found` even when nothing had changed; on that layout the script passes
`-plugin-path` explicitly. Four incremental runs on Xcode 27.3 never produced the error.

If that error does appear, it is often a red herring. A genuine compile error in one run can
make the next incremental run report this instead of the real problem, so look for an
ordinary error first.

Use Swift Testing (`import Testing`, `@Test`) for new tests. Acceptance cases are data files under `Tests/Fixtures/` (input, expected output, profile, dictionaries), so the CLI, the tests and other agents share the same cases.

## Layout

```
Package.swift                 # name is set explicitly; the directory name has spaces
Sources/
  SayingTypeCore/              # pure Swift: no AppKit, AVFoundation or WhisperKit
    Text/                     # AnnotatedText, Layer, Edit, ScriptNormalizer, ConversionGuards,
                              #   PhraseTable, WordDivision, TaiwanSpellings, ChangeSummary
    Resources/opencc/         # OpenCC's two tables and its licence: data, never edited
    Dictionary/               # TermDictionary, DictionaryLoader, DictionaryResolver,
                              #   TaughtTerms
    Rules/                    # Rule, RuleLoader, RuleEngine
    Pipeline/                 # Pipeline, TranscriptionEngine, ContextEngine
  WhisperKitEngine/           # the only target that may import WhisperKit
  Qwen3ASREngine/             # the only target that may import MLX
  AppleSpeechEngine/          # the system's recogniser, and SpokenPieces, what is done
                              #   with the pieces it answers in
  SayingTypeCommands/         # every command, as a library: correct, transcribe, live,
                              #   bench, teach and the rest; FileCommands for the app
  SayingTypeCLI/               # `sayingtype`: an entry point and nothing else
  SayingTypePlatform/         # AppKit, AVFoundation, Core Audio: recording, keys, insertion
  SayingTypeInterface/        # SwiftUI in AppKit windows: indicator, result, settings,
                              #   history
  SayingTypeApp/               # the menu, and the controller that joins the rest together
Tests/
  SayingTypeCoreTests/
  SayingTypePlatformTests/    # the recorder with a scripted device, the key policies,
                              #   what is done with what an app says about its focus
  SayingTypeInterfaceTests/   # settings and panels; draws or shows them only when asked
  Qwen3ASREngineTests/        # no model needed, except InstalledModelTests, which skips
  AppleSpeechEngineTests/     # joining the pieces; the recogniser itself is never asked
  Fixtures/acceptance/        # acceptance cases as YAML data, not inline strings
  Fixtures/script/            # everyday Taiwan words that script conversion must not touch,
                              #   and everyday sentences it must get right from Simplified
  Fixtures/audio/             # generated by Scripts/make-fixture-audio.sh, git-ignored
Scripts/                      # test, lint, make-app, make-signing-cert,
                              #   make-fixture-audio, as-app, make-mac-icon
branding/                     # the logo as the user gave it, and mac/, the icon's master
dictionary/                   # global, books, people, ai, programming, projects/
rules/                        # default, writing, coding, chat
docs/                         # measurements.md (the evidence base), backlog.md
```

Hard rule: everything between ASR output and cursor insertion lives in `SayingTypeCore` and
runs under `./Scripts/test.sh` with no audio, no GUI, no permissions and no network. The app
and the CLI are thin shells around it.

**Personal data never goes in this repository, which is public.** One person's own
dictionary lives in `~/Library/Application Support/SayingType/dictionary/`, their own rules
in `.../SayingType/rules/` and their bench recordings in `.../SayingType/bench/`
(`UserLocations`). The personal dictionary is merged after the shipped ones, so it wins,
and the personal rules run after the shipped rules; the app and the CLI pass both in, and
tests never do. Do not copy terms, names, corrections or rules from those files into code,
tests, fixtures or docs: invent neutral examples instead.

`dictionary/` and `rules/` stay at the repository root as user-facing configuration rather
than becoming SwiftPM resources, because SwiftPM resources must live inside a target
directory. Tests find them from `#filePath`, and `Scripts/make-app.sh` copies them into the
bundle's Resources.

## Architecture

### Pipeline (order is fixed)

Microphone → Audio/VAD → Context Engine → ASR → Dictionary Resolver → Rule Engine → Optional LLM → Cursor Output

- **Context Engine** runs before ASR. It decides the active profile and dictionaries (from the frontmost app; later per project) and can feed vocabulary hints to the engine as a Whisper prompt. Per-App Vocabulary, Per-Project Vocabulary and context-aware dictionary retrieval plug in here later. Keep the seam, do not build them in the MVP.
- **ASR** sits behind a `TranscriptionEngine` protocol. `Qwen3ASREngine` is the default, `WhisperKitEngine` the second, `AppleSpeechEngine` the third. Planned: `WhisperCppEngine`, `CloudEngine`. Nothing outside `WhisperKitEngine` may import WhisperKit, and nothing outside `Qwen3ASREngine` may import MLX.
- **One rule runs before the dictionary**, the one that joins `A P P`, because it makes the word the dictionary then looks for. It may not touch what the dictionary finds without it. Every other rule runs after.
- **Script normalization** (Simplified → Traditional, Taiwan variant) is a mandatory step right after ASR. Qwen3-ASR writes Simplified throughout and Whisper has mixed Simplified characters in, and dictionaries and rules are written in Traditional only. The converter is ICU's, with `ScriptNormalizer` deciding which of its changes to make; text that is already Traditional is left alone. On Simplified text OpenCC's phrase table is laid over ICU where the two differ and the table has earned belief. Only its character conversion is used: its vocabulary table (软件 to 軟體) would be rewriting what was said.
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

- Load order: `global.yaml` → topic files → `projects/*` → `added-in-app.yaml`, the words taught in the app; later entries win on conflict. Extend the schema only additively. An entry with `extends: true` adds its aliases to the term of that name and declares nothing.
- Longest match first, left to right, non-overlapping. Matching the canonical form itself is a no-op, so **the resolver must be idempotent**: `resolve(resolve(x)) == resolve(x)`, and `《奧德賽》` must never become `《《奧德賽》》`. Test this explicitly.
- Match tiers in priority order: exact alias → pronunciation match → fuzzy. Chinese ASR errors are homophones (奧德塞/奧德賽, 卡謬/卡繆, 歐拉馬/奧拉馬), so "fuzzy" means phonetic similarity (pinyin or zhuyin, tone-insensitive first), not character edit distance. English terms match whatever their capitals. A different spacing is a different alias and has to be listed (`Whisper Kit` for `WhisperKit`); backlog 27f. Fuzzy matches need a minimum length and a threshold; never fuzzy-match a single character.
- A canonical form may add punctuation (《》 for titles, 「」 for concepts). Such entries are context-sensitive (「荒謬」 as Camus's concept vs. 很荒謬 as an adjective), so scope them to project dictionaries rather than global ones.
- Every substitution is logged with its tier so the app can show it and the user can undo it.

### Rule Engine

Rules are YAML data in `rules/`, applied in file order, deterministic, and unit-tested as before/after pairs. A person's own rule files run after them. A rule's edit is only the characters it changes, whatever its pattern matched. Expected rule kinds: punctuation normalization (full-width in Chinese text, half-width in code), CJK/Latin spacing, optional filler removal (built for a clause that is only 嗯 or 哦, off until asked for; 那個 and 就是 cannot be told from words by a rule), number formatting, and conjunction normalization with structural context. A rule says what to write with `replace`, or with `translate`, a table from one character to what it is written as, for what one replacement cannot say. A rule with `enabled: false` waits for `enable:` or a setting; a rule that removes text leaves a record of it. Rules may read dictionary spans and their categories. Rules may not modify text inside a dictionary span.

### LLM (Polish mode only)

Local via Ollama. The prompt forbids adding, removing or reordering content. Dictionary spans are protected: after the LLM returns, verify that every canonical term is still present verbatim and that the length stays within a bounded ratio of the input. On any violation, discard the LLM output and return the Correct-mode result.

### Cursor output and platform constraints

- Insertion order: Accessibility API on the focused element, then fall back to pasteboard + ⌘V with the previous pasteboard contents restored. Synthesized keystrokes cannot type CJK reliably. An application that names no focused element is pasted into all the same; only a password is refused.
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

- Reliable dictation first, agents later. No RAG, meeting transcription, automatic routing between models or a full Prompter in early milestones. Keep the seams (engine protocol, Context Engine, dictionary layers) so they can be added. Qwen3-ASR was brought forward as a second engine on 2026-12-16, at the user's decision, because it measured four times quicker, and made the default on 2026-12-19, at theirs again; the person chooses the engine, nothing routes.
- Every milestone must run and be testable end-to-end on this machine. A milestone that only compiles is not done.
- A change that makes the system "improve" the user's wording is wrong by definition unless it lives inside Polish mode.
- Future scope to design for but not build now: Per-App Vocabulary, Per-Project Vocabulary, context-aware dictionary retrieval, Ollama polish, meeting transcription, conversation context, real-time prompter, and an iPhone app (the user asked for it on 2026-12-18 as a later goal). The last is one more reason logic belongs in `SayingTypeCore`, which imports no AppKit; `ROADMAP.md` says what carries over and what does not.
