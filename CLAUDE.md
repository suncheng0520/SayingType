# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project

**Name: SayingType.** You say it, it types it. Modules are `SayingTypeCore`,
`SayingTypeCommands`, `SayingTypeCLI`, `SayingTypeApp`; the command is `sayingtype`; the bundle is
`SayingType.app` with the placeholder identifier `dev.sayingtype.SayingType`, which needs
settling before anyone else builds it because TCC grants are keyed to it.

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

## Status (2026-12-29)

The text pipeline works and is tested. `sayingtype correct` and `sayingtype transcribe` both
run end to end, with either engine. The menu-bar app exists and dictates. 480 core tests in
54 suites, 116 platform tests in 9, 94 interface tests in 12, 116 Qwen3-ASR engine tests in
9, 13 built-in engine tests in 1 and 374 phone tests in 24 pass: 1,193 in 109 on the `ios`
branch, which has all of `main` as of `f2a1360`. Eight of the Qwen3-ASR tests run the real
model and are skipped on a machine that does not have it, CI included, and in a worktree
that has not run `Scripts/make-fixture-audio.sh`, because the recording they read is not in
git. Fifteen of the interface tests draw the screens, the menu-bar mark or the real windows, and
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
  open. The phone's `DictationModel` always logged it and shows the sentence as it was
  heard. `docs/measurements.md` section 58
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
  under the key it always had. **On the phone all three are always asked for and nothing
  on its screens says so** (`PhoneSettings.fillerRules`, a test holds them to
  `Rule.fillers`), at the user's word: what is said to a phone is short. A person's own
  rule file can still switch one off. In 2.4 million characters of macOS's Taiwanese text they
  change one place, a slip of Apple's. **The user asked whether a small language model should do the tidying.** Apple's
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
  which is in the core. Its correctness standard is agreement with mlx-audio's Python,
  stage by stage, down to identical output tokens; `docs/measurements.md` section 25.
  Build it for release: unoptimised MLX is three times slower.
  **Made ready for a phone on 2026-12-27, with not a token changed** (section 65). An
  error of MLX's at one of the three places where a decode makes it compute is thrown;
  it used to end the program, and one anywhere else still does. `release()` lets the
  model go, `longestPiece` says how long a stretch is decoded in one go, and
  `mayDownload: false` loads what is in the models folder or throws, and asks nothing of
  the network. The Mac uses none of the three. **Every decode begins by waiting for what
  the one before left** (`Qwen3ASRModel.settle`): one that writes text ends with a step
  begun and thrown away, and when that fails MLX hands the failure to the next sentence. It was
  refused for nothing, three times of three, until the waiting was put there; a sentence
  that failed itself recovers without it, which is why it looked needless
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
  when the place cannot be found. What is typed never had the fault. Measuring it showed
  two that are open: Whisper drops text and punctuation across pauses, which Qwen3-ASR
  does not (backlog 18e), and a recording over a minute is joined with full stops in the
  final text too (18f). Section 34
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
  times and joined with full stops (backlog 18f). **`DictionaryResolver` works out a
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

The phone app is begun, on the `ios` branch only (2026-12-25, at the user's word; built
in another session and reviewed in this one). The user said its shape on 2026-12-24: one
app that is the place of control, and a keyboard inside it that is switched on in the
system's keyboard settings. `iOS/` holds an Xcode project with two targets and no code of
its own; its sources are the folders `iOS/App`, `iOS/Keyboard` and `iOS/Shared`, which
both compile, and everything else is this package. **It is on a phone, and the user has tried it** (2026-12-25 and 26): signed
with their free account from the command line and installed, and by their account
`zh-TW` is recognised on the device, roughly right, and the keyboard is refused the
microphone. Its screens were photographed in a simulator. A free account's build stops
opening when its profiles end, seven days after Apple made them: **the present two on
2027-01-04 at 06:51 UTC**. Installing it again does not add to that, because a build is
signed with the two that are on the Mac. New ones come from Apple
(`-allowProvisioningUpdates`), before the old have ended if those are moved out of
Xcode's folder first (done on 2026-12-27 and again the day after, section 69), and the
user is asked each time. **On the phone since 2026-12-29, 08:00: Release from `7fdb2db`**,
over the build before it, with the same signing. The smaller model's files are beside it;
they stayed through every install before this one.
**The build of 2026-12-26, 21:42, made from this branch and not a trial, the user
tried that evening**: by their account the orange dot came on and the words were
typed where they were, with some of them wrong; **with the window pushed off the
edge of the screen the key still worked and the dot went out after the stop; and a
sentence left without a stop was ended by itself, typed nowhere and kept in the app's
list**, which is the case the fourth trial build failed. Each was tried once or a few
times, they did not say how many, and nothing else of it has been tried. Whether the
keyboard's cancel or the app's watch ended that recording is not known: the build
keeps no record.
They asked whether the window can be smaller: a person can pinch it and can push it
off the edge, and an app with this kind of window is given no say over its size, only
the shape of the picture (the headers were read; the video-call kind is the one that
may ask for a size). Five trial builds went before it, made from copies of the
sources outside the repository; the fifth is the one the user tried and liked, and its
way is what was written again here, not its code. The trials' record of times and
codes, with no words in it, is still in the app group's `Library/Caches` on the phone
until the app is deleted; the user has not been told what to do with it.

- The app: one button, a tap to begin and a tap to end, `AppleSpeechEngine` unchanged with
  `zh-TW`, and `Pipeline` in Correct mode with the shipped dictionary and rules. What a
  tap means, which opening of the microphone is the live one, the sentence left for the
  keyboard, what is done with a request from the keyboard's key (`KeySignal`,
  `KeyAnswer`, `KeyWatch`, `StandingBy`), what that key does (`KeyDictation`), which face
  the round button shows (`ButtonFace`), how far out its ring stands (`VoiceRing`), when
  a held delete takes the next character (`HeldDelete`) and the keyboard's words
  (`KeyWords`) are values in `SayingTypePhone`, tested on the Mac. **`DictationModel`, `Standby`,
  `KeyboardModel` and `KeyboardViewController`, which join those values to the
  microphone, the window and the text field, have no tests**: they are read, by the
  builder and then by the reviewer, and tried on a phone.
- **A person can choose the smaller model in place of the built-in recogniser, and it
  wrote its first sentence in the app on the user's phone on 2026-12-27** (section 69).
  By their word it was exactly what they had said, and a few minutes later they dictated a
  message with the key in another app, which has the full stops only the model writes. How
  long any of it took nobody has read out. Some days of use come next, and the download in
  the app is built only if the user wants to keep it. (Steps 3 to 5 of its design; `ModelUse`, `SentencePlan`, `PhoneSettings`, `LoadMark` and
  `ModelRunner` in `SayingTypePhone`, `ModelFiles` in the engine's target,
  `ChosenModel.swift` and `Recogniser.swift` in the app). The row 辨識 opens the sheet
  where it is chosen, with 句尾加句號, 刪掉模型 and the licences. The built-in recogniser
  is what a person has until they choose, with nothing saved; until then no engine is
  made, and `ModelRunner` is the one place that makes one.
  **It can be chosen only when its five files were read and are the published ones**
  (`ModelFiles`, section 68): sizes first, then SHA-256, off the main thread, and what
  was found is written down beside the folder so that a gigabyte is read once. The date
  it goes by is the disk's own of the last change, not the one a file carries, which a
  tool that copies may set. They come by cable, with `Scripts/phone-model.sh`, whose
  half that touches a phone has run once, 30 s for 1011 MB, **and is asked of the user
  each time**; the app makes the folder when the sheet is opened and marks the models
  folder as not for backup. `Qwen3ASREngine.forThePhone` is the one way the app makes
  the engine, and it fetches nothing.
  **A load that ended the app is not begun again by itself**: a file is there while a
  load is under way (`LoadMark`), and a launch that finds it goes back to the built-in
  recogniser and says so, or the app would end at every opening. Swiping the app away
  in the middle of a load does the same.
  **Nothing may wait for the model without a limit.** 刪掉模型 did, and a model that hung
  could not be deleted, which is when somebody would; `ModelRunner.settled` gives up
  after ten seconds.
  **The explanations are behind a mark, as in the Mac's settings, and short**
  (`NoteMark`), at the user's word on seeing the first pictures: too many words, and it
  annoyed them. How the model stands, and what a person has to do, is always in view, in
  a handful of characters. Put a new setting's words behind a mark. Nobody has pressed
  one.
  **A sentence has one writer and is never without one**: it is the model's until the
  model answers or until it is handed over, once, and then nothing the model says of it
  is taken. It is handed over when the model throws, when its time is up (1.5 s and a
  tenth of the recording) and when the app is off the screen with no window up. The
  model is loaded only where it can be used, and only when the phone says at that moment
  that 2600 MB are left, a figure that was chosen and not measured. One sentence waits
  for a load; the next does not wait for the same one. A refusal rests the model until
  the app is next on the screen or the person chooses it anew. A decode that never
  answers being called off, or a second one running that goes over its time, ends it
  until the app is opened anew, because its memory could only be had back by waiting for
  it. A test walks every order of fourteen events five deep.
  **Everything asked of the model goes through the runner's one chain, in the order it
  was decided; do not start a task of your own beside it.** "Active" said again after the
  notification shade is not coming to the front. **A stand-in must write as the real one
  writes**: the model's wrote Traditional, and so no photograph showed that on a phone
  every sentence would have had its Simplified text under it; it writes Simplified now,
  and `Pipeline.heard` gives what was heard in Traditional and only when a word was
  changed. **MLX is linked for everybody**: the app's program is 28.9 MB where it was
  4.0, and six of MLX's files run a little when it is loaded, which makes no graphics
  device. What that costs a launch on a phone is not measured. Section 66
- **The keyboard is a round button in the middle with a column of keys either side**
  (2026-12-27, backlog P21; the user's choice of two drawings, 「選中間大圓鈕那個，做好
  給我看 可以的話，可以跟 UI 的顏色一樣。」; on their phone since the day after, where they
  dictated with it and spoke of nothing amiss). ， 。 ？ stand on
  its left, a delete, a space and a return on its right. No letters, and no word on the
  button: the user said on 2026-12-26 that a microphone symbol is enough. **The button is
  the app's own.** `ButtonFace` says which of four faces either of them shows and
  `iOS/Shared/RoundFace.swift` draws it for both: change a colour or a symbol there and
  nowhere else. **Red means that the microphone is open, and nothing else is red**:
  pressed and not yet answered it is grey with a spinner, where it used to turn red at
  the press. Under it is one place, the app's clock while the app listens and otherwise
  a remark in two short lines (`KeyWords`; a test holds their width). A remark says what
  mends the matter: an app that keeps a sentence refuses every press until it is opened
  (backlog P18), so no answer says 到 SayingType 看看 and not to press again.
  **A delete that does not stop eats somebody's text.** Held, it takes one character
  every tenth of a second, never a word, and it ends at the lift, at a cancelled touch,
  when the keyboard goes, when the app it is in leaves the front, and by itself after ten
  seconds (`HeldDelete`). Keep every one of those ends. The light tap when the button
  turns red is the keyboard's to make, because the system plays none for an app that is
  not in front; whether it is felt the user has not said.
  **The ring round the button moves with the voice and with nothing else** (2026-12-28,
  backlog P22, at their word: 「讓那個外圈能夠去浮動，我才知道是不是有在講話」; on their
  phone since that afternoon, where it moves and they said it looks all right, with more
  rounds to come). It is there so that a person sees
  that they are heard: never give it a motion of its own. The app says how loud the voice is, a number and
  never sound, twenty times a second in eight bytes that both programs map
  (`LoudnessLine`), and only while a recording the key asked for is in hand; a number a
  quarter of a second old counts as silence. `VoiceRing` says how far out the ring
  stands, and its `floor` and `full` are guesses that a phone has to settle.
  **The keyboard holds nothing of the pipeline, reads nothing of what is typed around it,
  has no network code, and opens one app, its own, for a trip and nothing else; keep it
  so.** It cannot listen and
  no longer says it wants to: the microphone's description is gone from its plist with
  `MicrophoneProbe`. It links `SayingTypePhone` and nothing else of the package.
- **Standing by is built, at the user's word** (2026-12-26). They tried the fifth trial
  build, said it seems to work and to build it now without waiting, and asked for the
  key to say 麥克風 or show a microphone, since the small window shows the state. 鍵盤待命
  on the app's screen puts up the system's picture-in-picture window with a picture the
  app draws: its name and 待命中, 聆聽中 or 辨識中 (`Standby`). While it is up the
  system leaves the app running, and the keyboard's key can ask it to listen without
  anybody leaving the field they type in. **The window goes up at that tap or for a trip
  (the next entry), and never otherwise**, and comes down at the switch, at its own
  close button, when the system takes it, or after ten minutes with no sentence, the
  user's figure of 2026-12-28 where five had been chosen for them. **The system does not obey
  `stopPictureInPicture()` while another app is on the screen**, and says nothing
  (2026-12-27, sections 62 and 64): on the phone a window asked to go at 300 s went at
  729 s, a second after the app was opened, and a simulated iPad did the same. So one
  that has been asked and has stayed, with the app not in front, has its picture taken
  away (`StandingBy.asking`, `contentSource = nil`), which brought it down there in under
  a second. In front nothing is different. **A layer whose window went that way is not
  used again**: the next window went up black, with nothing wrong in the log and the
  layer saying it was rendering, so `CardView.renew` makes a new one and `prepare` a
  controller for it. **After any change to how a window is brought down, photograph the
  next one.** On the phone since the evening of 2026-12-27, where nobody has yet said
  that they saw a window go this way. `end` writes a line when it
  first asks (`asking the window to go after N s`, with one of the code's two reasons)
  and one when the picture is taken away. The count is from the last sentence and not
  from the window going up. That is the likely reason the window was still up eleven
  minutes on in the trial of section 60, which the reviewing session first told the user
  was a fault: its pictures show 清除, which stands only when a sentence has been
  recognised since the app started, though the user said 「沒有說過話」. **It is a
  window made for film**:
  Apple says nothing either way about this use, so App Review may refuse it and a
  release may end it. The window is public calls only and says what it is, and **the
  video-call kind of window, which Apple's header keeps for a call that is active, is
  not shipped without the user's word for exactly that**. The window shown, and a press
  to begin and a press to end, were chosen for the user and are theirs to change
  (backlog P14).
- **A press with the app not standing by is a trip** (2026-12-28, backlog P23, at the
  user's word: 「當沒有待命的時候，能不能自己切到 APP 上，然後再切回來到原本的畫面，並且
  開始可以錄製聲音」, and, told what it rests on and what it may cost, 「就照第一個做吧」;
  built in another session and reviewed in this one). The keyboard leaves a request in
  the shared folder and opens SayingType by its address; the app listens at once, puts
  the window up and goes back by itself to the app they were in, where the keyboard that
  comes up takes the recording. **It is on the user's phone since 2026-12-29, and no
  press of it there has been reported. A simulator cannot say whether the return
  works**, because its record names no other app. Tell nobody that it works until the
  phone has said so.
  **It uses two things Apple has not published, and may use no third without the user's
  word for exactly that**: which app the keyboard is in (one process number read in the
  keyboard, one record read in the app), and opening that app again. `HostApp` is the
  one file in the app that has them, and `Runtime` holds each to its shape before it is
  called. Nothing unpublished is looked up until a trip needs it, so an ordinary launch
  touches none of it. **No method is replaced and nothing runs as the keyboard's program
  loads**, which other projects do to learn more: a keyboard that crashes ends
  somebody's typing. The price is that a trip from Spotlight, a share sheet or a
  notification's reply closes that place and loses what was typed there; the user was
  told on 2026-12-28.
  **Which app it was is in one field of memory until the return is decided, and nowhere
  else**: in no log, no file, no address and nothing the screen shows. The keyboard
  gives a number and never a name, and a name is believed only when it comes with that
  number (`HostPairing`), because the record can name an app the person has left.
  **The microphone first, then the window, then the return, and every failure has one
  answer**: the app stays in front, still recording, with a line that says how to go
  back by hand and a small 取消 that keeps the sentence. Nothing on that screen may look
  like the way to finish. `Trip` is all of it as a value. A request for a trip is good
  for 3 s from the press, so an app that takes longer to start shows its ordinary screen
  and opens no microphone. A trip's recording leaves the front only with the window up,
  and is ended, its sentence kept, when no keyboard has said within 8 s that it is there
  for it (`KeyWatch.longestUntaken`); after that the 3 s below hold as for any other.
  **A simulator build has no microphone in it, always** (`NoMicrophone`): the one it
  would open is the Mac's, and a trip begins a recording that nobody pressed for in the
  app. Section 71
- **The audio session is play-and-record from the moment the app starts and is never
  another kind** (`PhoneRecorder.settleSession`). A recording makes it active and the
  end of one makes it inactive. **Do not set another category for a recording**: a
  record-only session took the window down 0.7 s later on the user's phone, four times
  of four. Two recordings is all that "play-and-record keeps the window" rests on.
- **A stop or a cancel is obeyed whenever a recording is in hand, whatever its age and
  whatever has become of the window. Only a start asks for the window**, and for a
  request at most 2 s old, an idle app and a recogniser that is ready (`KeyAnswer`).
  The fourth trial build asked for the window before a stop; the system had taken the
  window; **the microphone stayed open for the two minutes of the limit and 117
  characters were typed that nobody asked for**. A recording the key began is watched
  by a clock that belongs to that recording and not to the window, and ended when the
  keyboard has said nothing for 3 s (`KeyWatch`); the keyboard sends a cancel when it
  leaves the field. **How a build closes the microphone is read before the build goes
  on anybody's phone.**
- What the app acts on is a request in the folder the two share, removed before it is
  acted on. The notification that goes with it says only "look", because any program on
  the phone can post one. **The app has an address since the trip, and the address means
  nothing either**: any program can open it, what stands after its name is not read, and
  opened with no request waiting the app does nothing.
- **`HandoffStore` writes dictated text to disk, and only for a press of the keyboard's
  key**: one file, marked with the press it answers, left only while that keyboard is
  still saying it is on the screen, taken once, and removed by the app 7 s later if it
  was not; anybody who finds one over 30 s old removes it unread, where that was ten
  minutes while a person carried a sentence across by hand. **A sentence is typed only
  where it was asked for**: by the keyboard whose press it answers, within 6 s of the
  stop, while that keyboard is on the screen (`KeyDictation`). The app may say that the
  sentence it is recognising needs longer, 30 s at the most, and the keyboard waits that
  long; it says so only of a sentence the smaller model was given. One that comes later is
  removed and stays in the app. It is not a history and must not become one. "Once" is
  kept by removing the file, so a sentence that cannot be removed is not typed
  (`Taken.stuck`). The file asks to be locked while the phone is, which the simulator
  does not enforce. 交給鍵盤 and 貼上剛才那句 are gone; 複製 stays, and a sentence said
  with the app's own button is written nowhere.
- The app leaving the screen ends a recording, unless it came by a trip and leaves with
  its window, and recognises what was heard, with time asked of the system for it. A failure that follows an absence is not believed the
  first time (`Absence`): the sound is still in memory and is given to the engine again,
  at once or when the app returns. **An app the system ends while it is away loses the
  sentence**; keeping the sound on disk would mend it and is to be asked first. Copying
  is the ordinary pasteboard, which Universal Clipboard carries to a person's other
  devices; whether it should stay on the phone is backlog P10, the user's to answer.
- **A keyboard may not listen**: a trial control in the keyboard was refused on the
  user's phone fourteen times of fourteen, and again in a later trial build, at the
  start of the audio engine, with the audio session's unspecified error (`what`), as
  Apple's guide says it would be. `docs/measurements.md` section 52 has what was
  read and three shapes: A, the key opens the app listening and the sentence types
  itself when the person comes back by the system's arrow; B, the app stands by with
  the microphone open off the screen; C, the keyboard records through a hidden web
  view, which is no API. **B and C each break something this product says** (a
  microphone open unseen; the pipeline and a web engine inside the keyboard) and are
  not to be built without the user's word for exactly that. What is built is neither:
  the app stands by with the microphone shut. **Nothing Apple offers brings a person
  back to the app they came from or says which app that was.** This session told the
  user on 2026-12-28 that it was therefore impossible, and was wrong: others do it by
  what is not published, and so does the trip above.
- **The user chose A, tried it, and did not like the trip** (2026-12-25 and 26). A trial
  build showed it working on their phone: the key opens the app listening within a
  quarter of a second, the system draws its arrow, and the sentence is typed by itself
  on return, six times of six. **The keyboard that types it may be a new process** (four
  in one evening), so nothing may be kept in the keyboard's memory that a sentence
  depends on across a trip. Nothing of that build is in the repository. What they found
  wrong was going back by hand, which they took to need a press of stop first; the trip
  above was written anew and is meant to go back by itself.
- **The phone's engine is the system's recogniser, and Qwen3-ASR as the Mac runs it
  cannot take its place in the shape that is built** (read and measured on the Mac on
  2026-12-26, at the user's word after some words were misheard; nothing was done on a
  phone; section 57). A sentence is recognised with the app off the screen, and Apple's
  documentation refuses the graphics processor to an app that is not in front, with no
  exception stated for a window; MLX on the processor took 140 s for a 6 s sentence on
  the Mac. Whisper's 626 MB model is not ruled out, on the processor alone, or on the
  Neural Engine with an entitlement iOS 27 newly asks for in the background, which
  would be registered with Apple and is the user's to say. It is about four characters
  in a hundred better than the built-in recogniser on the 25 recordings, and slower.
  **The trial was made on the phone on 2026-12-27, at the user's word for that trial
  alone** (「進行下一步」, then 「可以，下載模型，做好就裝」), after the dictionary, which
  they had put first; section 60. From a copy outside the repository, with the model in
  the bundle, the microphone never opened and the network never asked, and the
  repository's build put back the same morning. **One run, three invented sentences in
  a generated voice**: behind the window the Neural Engine recognised a sentence in 2.0
  to 2.7 s with no entitlement, and wrote what the Mac writes; the processor alone took
  6.3 to 8.3 s and is dropped. The first load for the Neural Engine took 90 s, Core ML
  kept 2 GB of its own beside the model's 627 MB, the app is given 3375 MB in front and
  behind alike, and the Neural Engine takes 1.1 GB of it while it works. One empty
  Metal command buffer behind the window completed, which was not expected and says
  little of MLX: it had no work in it. **Nothing is built of it, and neither thing that
  could follow is begun without the user's word**: Whisper on the Neural Engine in the
  app, which rests on an allowance Apple's notes say is not there; or whether
  Qwen3-ASR's 0.6B can recognise behind the window, whose first part is on the Mac
  alone and may end it. **That first part was made the same day, at the user's word
  「Ｂ」; section 61.** `Qwen3ASREngine` loads the 0.6B at 8 bits, 1.01 GB, as it stands.
  On the 25 recordings, all four run that day: 17.6% as recognised and 17.0% corrected
  in 0.11 s, against 19.2% and 18.6% in 1.12 s for Whisper's 626 MB model, 22.1% and
  21.5% for the Mac's built-in recogniser, and 16.4% and 15.4% for the 1.7B. Its peak
  footprint on the Mac is 1.8 to 2.8 GB, the last for a two-minute recording, under
  the phone's 3375 MB; the 1.7B's is over it from the first sentence. One voice, 25
  sentences, and a Mac's memory. It passed the line drawn before measuring.
  **The second part was made on the phone the same afternoon**, at the user's word for
  one trial, 「可以，做手機上的第二步，沒有說過話」: one build, run twice, section 62.
  Behind the window, 2 s, two minutes and four minutes after the app left the screen, a
  buffer with work in it completed, MLX multiplied right, and a 5.9 s sentence took 0.47
  to 0.76 s and came out as the Mac writes it. The app held 1776 MB at the most of its
  3375. Every part of the line drawn for it was met. **It ran on no promise**: Apple's
  page still refuses the graphics processor in the background, a refusal was never seen,
  and no locked phone, no recording over 20 s and no voice but a generated one was
  tried. MLX does not run in a simulator. It ends the program at a failed buffer only
  when nobody has set a handler, and the engine sets none; sections 57 and 60 had that
  wrong. **A trial's screen must say which of its parts were not run**: the first run
  was cut short by the app coming back to the screen, and the screen called it finished.
  The user asked to read a design first, 「可以，先寫設計給我看」. It is written, in no
  repository. **Its first step was a measurement on the
  phone, made the same day at their word 「可以，做測量版，做好就裝」; section 63.** On
  their 25 recordings, corrected, the 0.6B has 86 characters wrong of 506 and the
  phone's own recogniser 109, over the line of 15 drawn beforehand, at 0.46 s a sentence
  against 0.18 s. Resampled, the 23 between them is anywhere from 4 to 43: one voice, 25
  read sentences. Both came out as they do on the Mac, so a comparison of these two can
  begin there, with no phone. **Holding the two to each other gives little**: the better
  version at every place where they differ would leave 75, nothing here can tell which
  that is, and 47 are wrong the same way in both. **A part that cannot be rehearsed has
  to say why when it fails**: the built-in rounds ran for the first time on the phone,
  and as first written a recording with no answer was only counted. **It was built that
  evening, at the user's word 「要」, and is on their phone** (sections 65, 66, 68 and
  69): a recogniser that can be chosen, 內建 staying the default and writing any sentence
  the 0.6B does not answer in time. This first version came by cable, for them to use
  for some days; the download waits for their word after that. The trial copies are in
  the other session's scratch folder and in no repository. Whisper answers nothing for
  `zh-TW`: it wants `zh`. Both
  engine targets compile for a phone as they stand; the keyboard must never link
  either. A trial's download, its build and the phone on the cable are each asked of
  the user when they come. The app already hands the dictionary's terms to the recogniser,
  **which measured as no help on the Mac or on the phone** (sections 43 and 63), so what
  is sure of a dictionary is the correction and not the hearing.
- **A person's own dictionary and rules on the phone** (2026-12-27, at the user's word,
  backlog P6, section 59). The app reads two folders in its own container, never the
  one it shares with the keyboard, which holds no dictionary. Three ways for files to
  get there, in the order the user chose: 「好，照這個順序做」.
  **Over the cable, done**: the Mac's three dictionary files and two rule files were
  copied in with `devicectl device copy to --domain-type appDataContainer` by the
  reviewing session and read back identical. **They are a person's own words: a copy
  prints counts and exit codes and nothing else, and the identifier and the phone are
  read from where they are kept and never printed.** Whether the app read them the
  user has not said: the build that was on the phone then read at launch only.
  **Taught in the app, and on the phone since 2026-12-27**, at the user's word for
  that build, 「手機接上了，做好就裝」: Release from `25bb44a`, signed with what was on
  the Mac so that Apple was asked nothing, installed over the build that was there.
  Nothing between it and the build before touches the microphone, the audio session or
  the standing-by window; every hunk was searched. **The user taught it a word there
  the same morning: 「找到了，可以教，句子有改對」.** They had first to ask where the
  button was: it is on a sentence's card, and after an install there is no sentence.
  That is the form, its button and the sentence put right, by a finger. Which keyboard
  they typed with they did not say, and nothing yet of 教過的詞, of taking a word
  back, of the counts in 測試資訊 or of the icon.
  教它一個詞 stands beside 複製 on the
  newest sentence and from a long press on an earlier one. The wrong word is selected
  in the sentence and fills 它寫成, the right one is typed, and the form says what the
  sentence would become before anything is kept; what may be taught and what it would
  do are the core's (`TaughtTerms.lesson`, `Pipeline.trial`), the Mac's code. 加入字典
  writes `added-in-app.yaml`, **the one file of the person's that the app writes**.
  教過的詞 lists what that file says and takes a word back, because a phone has no file
  to open; `TaughtTerms.remove` is the first thing here that removes from a person's
  file and is held to that file and that word, with tests that no other file changes.
  **The files are looked at before every sentence and when the app returns to the
  screen** (`PersonalFilesStamp`, as on the Mac), and 測試資訊 says how many terms and
  rules are in force and how many of the person's files were read, which is how to see
  that a copy arrived. The phone's log has those counts and never a file's name.
  **The Mac's taught words and the phone's are two files, on the phone too since
  2026-12-27**: the Mac's taught file is there as the last name in `projects/`, and the
  phone's own `added-in-app.yaml` holds no word, written as `TaughtTerms.render` writes
  an empty one. A second copy put them there, from a staged folder that was first shown
  on the Mac, on the user's files and by counts only, to give the dictionary the Mac
  has; read back, the phone's four files were the staged four and nothing else, with
  the two rule files still beside them. **`--remove-existing-content true` is never
  given for the app's container: it empties the whole space the copy is made into, not
  the destination folder**, which its help does not say. Tried on test files in the
  phone's temporary space, a copy into one folder with it set took away the folder
  beside it and one at the top; in the app it would have taken the settings and the
  rules with the old files. A folder copied onto one that is there writes over files
  of the same name and leaves the rest, so the Mac's taught file left the phone by an
  empty one being copied over it. Nothing here deletes one file on the phone: a file
  deleted on the Mac stays there. **`Scripts/phone-dictionary.sh` is the way to carry
  them again** (2026-12-27): it stages that layout, never a taught file under the
  phone's own name, checks it, and with `--to-phone` copies each folder onto the one
  paired iPhone on a cable and reads back the files it sent and no other. It prints
  counts and exit codes, has no option that removes and is not to be given one, and
  will not send a folder named by `SAYINGTYPE_OWN`, which is for trying it. Its staging
  was run on the user's folders, counts only; **its copy has run only against a
  stand-in for `devicectl`, never a phone**, and reading back one file at a time is a
  form of the command nobody here has run. A copy onto the phone is still asked of the
  user each time. **The dictionary stays in the
  phone's backups, by the user's word**: 「字典留在備份裡」. Do not mark the folder.
  **A half-typed word is not kept** (`HalfTyped`, in the phone's library, asked for in
  the review): a Zhuyin keyboard writes the sounds being typed into the field as text,
  so while either field holds a Bopomofo letter or tone mark there is no lesson and
  the button is off, and the press tries the fields again as they are before it
  keeps. That those sounds do reach the field as such letters is what it is built on
  and nobody has typed to see it; it does nothing for a keyboard that composes in
  Latin letters or in parts of characters. **The form tries the fields a quarter of a
  second after the typing stops, and a press tries them for itself**, because a try
  runs the sentence twice on the main thread: on the Mac 13 ms for 18 characters and
  66 ms for 124, not timed on a phone. What a try found is shown only beside the text
  it was found about. So 加入字典 is on whenever both fields hold something that has
  not been refused, and a press that is refused keeps nothing and says why.
  Not built: the import from the Files app, rules written on the phone, lessons going
  back to the Mac. Before the user's try it had run only in a simulator, from
  debug-only launch arguments, which a release build ignores, the form's own button
  among them
- **The phone app's icon is the user's logo** (2026-12-27, at their word:
  「logo 套用所有應用」). `iOS/App/Assets.xcassets/AppIcon.appiconset` is the iOS set
  of the pack they gave, the same bytes: one image with its dark and its tinted
  form. **Nothing in it is redrawn or recoloured here; a change to the logo is a new
  pack from the user.** The pack's originals and the Mac's icon are in `branding/`,
  and the Mac's menu bar shows the mark too. The app's target names the set
  and the keyboard has none. Seen on a simulator's Home Screen in its ordinary form;
  the dark and tinted forms are in the compiled catalog and nobody has looked at
  them. On the phone with the build of 2026-12-27, where nobody has said how it looks
- `AudioResampler` moved to a target of its own, `SayingTypeAudio`, because
  `SayingTypePlatform` imports AppKit. Nothing in it changed.
- **The user's bundle identifier and Apple team are in `iOS/Config/Local.xcconfig`, which
  git ignores, and in no file git keeps** (chosen 2026-12-25). The placeholder
  `dev.sayingtype.SayingType` stays in every tracked file, and the log's subsystem is
  that fixed string whatever the identifier. **Never choose a team in the project's
  Signing pane**: that writes it into the project file. A signed build's output names
  the team and the identifier on nearly every line, so none of it is quoted in a doc, a
  commit or a message. **Every product built on this Mac names the team inside it, a
  simulator build under the placeholder with no local config included** (found
  2026-12-26, in its simulated entitlements and its binaries), so no built product is
  ever shared or attached: only photographs and scrubbed logs. The user agreed to the certificate, this phone and this
  identifier; anything that registers something new with Apple is asked of them first.
  The main directory stays on `main`; the branch is checked out in a worktree beside it.

Known from the trial builds: the app and the keyboard do share the folder under a free
account; a request is acted on with the app off the screen, and the microphone was
listening 0.12 to 0.19 s after the key; the recogniser answers there too (19.7 s of
sound in 0.91 s, 120 s in 2.58 s). Still unknown on the phone, and section 56 lists
more: a sentence that comes late and the limit reached through the key, neither of
which has happened there; the watch by itself, with no cancel arriving; the window
closed by hand in the middle of a sentence;
a phone that locks itself while a sentence is being said, which the app cannot prevent
from off the screen (if the recogniser then answers `emptyResult`, `Absence` never
tries again and needs one more case); music, a call or Bluetooth headphones with a
play-and-record session; battery over an evening; where a dictation of a minute lost
characters, if it did. **The phone's log cannot be collected from the Mac without root**
(backlog P12), so a fault there is found by what the person reads from the screen, or
by a file a program writes under `Library/Caches` of the shared container, which
`devicectl device copy from` can fetch and the folder the sentence waits in cannot be.
**A record kept that way is asked of the user first, has no words in it, and must not
write when the keyboard comes up**, or it is a diary of when the person typed. The
system's own question
about speech
recognition says the sound is sent to Apple, above our line that says it is not; the
engine refuses when the device cannot do it alone. `iOS/README.md`,
`docs/measurements.md` sections 51, 52, 54, 56, 57, 59 to 66, 68 and 71.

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
- The build is SwiftPM-only by choice now rather than by necessity. Do not add `.xcodeproj` or `.xcworkspace` files. The one exception is `iOS/SayingType.xcodeproj`, which the user allowed on 2026-12-24 for the phone app's folder only: an app with an extension cannot be made by SwiftPM alone.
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
  Qwen3ASREngine/             # the only target that may import MLX, with its own tests
  AppleSpeechEngine/          # the system's recogniser, and SpokenPieces, what is done
                              #   with the pieces it answers in
  SayingTypeCommands/         # every command, as a library: correct, transcribe, live,
                              #   bench, teach and the rest; FileCommands for the app
  SayingTypeCLI/               # `sayingtype`: an entry point and nothing else
  SayingTypePlatform/         # AppKit, AVFoundation, Core Audio: recording, keys, insertion
  SayingTypeInterface/        # SwiftUI in AppKit windows: indicator, result, settings,
                              #   history
  SayingTypeApp/               # the menu, and the controller that joins the rest together
  SayingTypeAudio/            # resampling to 16 kHz mono; no AppKit, so the phone has it
  SayingTypePhone/            # the phone's decisions as values; Foundation only
iOS/                          # the phone app: an Xcode project, App/, Keyboard/, Shared/,
                              #   Config/
Tests/
  SayingTypePhoneTests/       # taps, openings of the microphone, the handed-over sentence,
                              #   the keyboard's key and its requests, its button's face,
                              #   its held delete and its words, a word half typed,
                              #   a trip to the app and back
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
                              #   make-fixture-audio, as-app, make-mac-icon,
                              #   phone-dictionary, phone-model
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
- **ASR** sits behind a `TranscriptionEngine` protocol. `Qwen3ASREngine` is the default, `WhisperKitEngine` the second, `AppleSpeechEngine` the third. Planned: `WhisperCppEngine`, `CloudEngine`. Nothing outside `WhisperKitEngine` may import WhisperKit, and nothing outside `Qwen3ASREngine` and its own tests may import MLX.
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
