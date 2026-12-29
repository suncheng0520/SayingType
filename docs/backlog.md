# Backlog

Work items grouped by milestone. Each milestone has to run and be testable on a real
machine before the next one starts, so there is no milestone whose only output is code that
compiles.

Nothing here has been filed on GitHub yet. `Scripts/create-issues.sh` turns this file into
issues once a remote exists.

Labels used: `area:core` `area:asr` `area:app` `area:dict` `area:rules` `area:docs`
`area:ci` `kind:bug` `kind:spike` `blocked`.

---

## M0 — Toolchain and skeleton

Done. Recorded here so the milestone history is complete.

- [x] Work around the broken Command Line Tools SwiftPM install without sudo
- [x] SwiftPM package with `SayingTypeCore`, `WhisperKitEngine`, `SayingTypeCLI`, tests
- [x] Confirm WhisperKit 0.18.0 builds, links and transcribes on this machine
- [x] Dictionary data files and the first two acceptance fixtures
- [x] `CLAUDE.md`, `AGENTS.md`, measurements

---

## M1 — Correct mode, text only

The milestone that proves the product idea. No audio, no GUI, no permissions. Everything
runs under `swift test`.

**1. Annotated text representation** `area:core` **done**
Segments carrying provenance, rather than a string plus offset ranges, so edits cannot
invalidate span positions. Neighbour queries by category, the continuation flag that keeps a
split run from duplicating its origin, and the insertion-gravity rule for a point exactly on
a span boundary are all covered by tests.

**2. Dictionary loader** `area:dict` **done**
Parse the YAML schema in `dictionary/README.md` with Yams. Load order `global`, topic files,
then `projects/`, later entries winning. Report a useful error with file and line for a
malformed entry rather than throwing a Yams error at the user.

**3. Dictionary resolver, exact matching** `area:dict` **done**
Longest match first, left to right, non-overlapping. Matching a canonical form is a no-op.
Done when `resolve(resolve(x)) == resolve(x)` is proven by test, including that
`《奧德賽》` never becomes `《《奧德賽》》`. That case is not hypothetical: the biased
decoder already emits canonical brackets sometimes.

**4. Rule engine** `area:rules` **done**
YAML-defined rules applied in file order, with span-aware conditions. Must express "replace
跟 with 和 only when it sits between two dictionary spans of the same category" without a
global replacement. Convergence and idempotence are checked by the engine itself and by
tests.

**5. Punctuation and script rules for the default profile** `area:rules` **done**
Half-width to full-width punctuation in Chinese context, Simplified to Traditional via the
ICU transform, spacing between Chinese and Latin runs. Measured ASR output mixes all three,
so each needs a fixture taken from real output rather than an invented one.

**6. Fixture-driven acceptance runner** `area:core` **done**
Load `Tests/Fixtures/acceptance/*.yaml`, run the declared mode and profile, assert the
expected output, the forbidden substrings, idempotence, and that no content was invented.
Skip a case whose `requires` is unmet rather than failing it.

**7. Acceptance case 001 passes** `area:core` **done**
The milestone's exit criterion. Case 002 passes too.

**8. `sayingtype correct` CLI subcommand** `area:core` **done**
Run the text pipeline from the shell with a chosen profile, and print what changed and why.
This is how the pipeline gets debugged without audio.

---

## M2 — Recognition

**9. `TranscriptionEngine` protocol and `WhisperKitEngine`** `area:asr` **done**
Audio in, transcript out, plus the vocabulary bias. Nothing outside this target imports
WhisperKit.

**10. Vocabulary biasing through `promptTokens`** `area:asr` **done**
Measured to fix nearly every proper-noun error at a cost of about 0.08 s when the dictionary
is small enough to send whole. With a large personal dictionary on a real voice it cost up to
0.75 s a sentence and fixed nothing measurable (section 24), so each engine now states its
own budget and WhisperKit's is zero.

**11. Context Engine, first version** `area:core` **done**
Choose profile and dictionaries, and select which canonical forms are worth the prompt
budget. Per-app and per-project selection land later; the seam belongs here now.

**12. Model management** `area:asr` **partly done**
The cache location is settled: SayingType's own folder, read from disk without contacting
the network. Still missing: download progress, and a first run that does not give up. The
default model is 1.5 GB and the app abandons a load after five minutes, which a slow
connection will exceed with nothing on screen to say why. The Qwen3-ASR model is 2.5 GB and
is given an hour, also with nothing on screen; its download reports progress to the caller
and the app does not show it. A partial file is thrown away and not resumed.

**13. Choose the default model** `area:asr` `kind:spike` **done**
OpenAI's large-v3-turbo, unquantised, on one person's real voice. Section 24. That is
the Whisper to use; the default engine is Qwen3-ASR since 2026-12-19 (13e).

**13a. Qwen3-ASR engine** `area:asr` **done**
`Qwen3ASREngine`, on mlx-swift, the dependency approved on 2026-12-16. The same accuracy as
Whisper's large-v3-turbo on the 25 recordings and a quarter of the wait, 0.23 s. Section 25.

**13e. Which engine should be the default** `area:asr` `kind:decision` **decided**
Qwen3-ASR is four times quicker and no less accurate on one voice. Before it replaces
Whisper it needs a second voice, a second microphone, and a first run that shows its 2.5 GB
download happening (item 12).

Decided on 2026-12-19 by the person using it: Qwen3-ASR. None of the three has happened.
What has is their own dictation with it, and 18e, which is a fault of Whisper's and not
a matter of speed. The three are still wanted, and the download most: item 12 is
now about the engine everybody gets. Section 36.

**13f. Does vocabulary help Qwen3-ASR** `area:asr` `kind:spike`
Thirty terms cost 0.07 s and changed nothing measurable, but none of the 25 sentences was
chosen to contain dictionary terms. Record sentences that do, then set
`vocabularyTokenBudget` from the result. Terms also move short phrases towards the silence
line, so measure that with it.

**13g. Smaller Qwen3-ASR variants** `area:asr`
The 0.6B model and 4-bit weights are not in the catalogue. Each needs its files
fingerprinted and a run of `bench`.

**13h. Long recordings allocate their memory a token at a time** `area:asr`
Harmless for dictation. A file of several minutes peaks at 4.4 GB, of which 2.5 GB is the
model, only because MLX's buffer reuse is capped. Preallocating would remove the need.

**13b. The silence gate was set on one voice** `area:asr`
-2.0 on the first token for the default model, -1.5 for the rest. Not measured: a cough, a
keyboard, another microphone, another speaker. `small` has no setting that both keeps
silence silent and keeps every sentence. Qwen3-ASR's verdict, the model naming the language
as None, has a much wider gap and was set on the same one voice.

**13c. Transcribe while speaking** `area:asr` **done**
`LivePreview`, in the core: the text so far, in the indicator, about a quarter of a second
behind with Qwen3-ASR and a second behind with Whisper. A preview only. What is typed is
still recognised once, from the whole recording. Section 26. Tried by the user, who on
2026-12-20 said twice that words going past took them out of what they were saying, so
the switch is off until asked for. Section 46.

**13i. A preview that does not fall behind** `area:asr`
Every attempt decodes from the beginning, so the delay grows by 0.05 s for each second
spoken, and past ten seconds the beginning has to be settled to stop it. Qwen3-ASR could
instead be handed the text the last two attempts agreed on and continue from there.

**13j. Previews from the built-in recogniser** `area:asr`
The Speech framework reports partial results of its own. Not wired, not measured. Seen in
passing in section 43: about a hundred in thirty seconds, with no times on them until
the piece they belong to is finished.

**13k. Keeping the history between launches** `area:app` **done, not yet switched on by anyone**
Decided by the user on 2026-12-22: what they dictate may be kept on this machine, so that
it can be counted. A setting, off until switched on; the newest 20,000 sentences or
50 MB, as lines of JSON readable by their owner alone; put back in the history window and
the menu at launch; a button that deletes all of it; switching it off keeps nothing more
and deletes nothing. `sayingtype words` counts what is kept and proposes what to add to
the dictionary, and writes nothing. Section 50. Open: search in the history window.

**13d. Bench sentences should say what was said** `area:asr`
About eleven points of every engine's error on the first 25 recordings are the reader
leaving the script. `bench` should make it easy to correct a sentence file after the fact.

**14. `sayingtype transcribe` CLI subcommand** `area:asr` **done**
Transcribes a file end to end through the whole pipeline.

**15. Acceptance case 002 passes from audio** `area:asr` **done from text**
Passes from its recorded text. Running it from the audio fixture in CI would need a model
download, so it stays out of the automated suite.

---

## M3 — The macOS app

**16. Menu-bar app shell without Xcode** `area:app` **done**
`LSUIElement`, hand-assembled bundle, `Scripts/make-app.sh`. AppKit rather than SwiftUI,
because this toolchain has no `SwiftUIMacros` plugin and `@State` is a compile error.
`Scripts/make-signing-cert.sh` prepares a stable identity; the keychain steps need a human
because they prompt for a password.

**17. Global push-to-talk** `area:app` **done, untested on hardware**
Carbon `RegisterEventHotKey`, which delivers both edges, works under any frontmost
application and needs no permission. Offered in the settings as toggles; the default trigger is
now 17a. Key repeat is
suppressed so a held key cannot start a second recording.

**17a. Modifier-only push-to-talk** `area:app` **done, untested by hand**
Right Command held alone for 0.5 s starts a recording and releasing it ends it; this is the
default trigger. Any other key, modifier or click during the hold makes it a shortcut: before
the threshold nothing starts, after it the recording is discarded. `ModifierHoldPolicy` holds
those rules with 15 tests; `ModifierHoldMonitor` is the listen-only tap, verified installed
and enabled in the running app through `CGGetEventTapList`. A lost key-up is caught by
polling the key state. Without Accessibility the default chord stands in and the tap is
retried every two seconds. Never driven by a real key press from this execution context.
The original note follows.
Holding right Option alone would be nicer than a chord, and Carbon cannot register it. Needs
a `CGEventTap`, which needs Input Monitoring and can be disabled by the system under load,
so it is a second mechanism rather than a replacement.

**17b. Dictating with the mouse, hands free** `area:app` **done**
Asked for on 2026-12-22: begin and end with the hand already on the mouse, and hold
nothing while speaking. The left button held still for 3 s (2 to 5) begins a recording
that goes on by itself; a ring by the pointer from 0.8 s, and at the threshold the
recording begins with the button still down (since the evening of 2026-12-22; it used to
wait for the release). Any movement before then gives the press up for the rest of it, so
a drag that pauses never begins one; a move after it is the application's drag, and the
recording goes on.
Two clicks of the middle button, or a click on the indicator, end it and type it; Escape
discards it; clicks elsewhere do neither. The middle button is withheld from the
applications for the length of the recording by an active tap that fails open. A
setting, off until switched on. `MouseHoldPolicy`, 31 tests; the taps have none. The
person tried the first version on 2026-12-22 and said it works; beginning at the
threshold has not been tried, and what to try is in section 49.

**18. Audio capture** `area:app` **done**
`AVAudioEngine` tap, resampled to 16 kHz mono float. The conversion is in `AudioResampler`,
separately from the engine, so it can be tested with synthetic buffers on a machine with no
working audio device; 8 tests cover it. It has recorded a person: the 25 bench recordings
and dictation by hand. The note that Core Audio would not start for a non-interactive
process on this machine stopped being true by 2026-12-18.

**18a. A device that changes** `area:app` **done, not re-run on the device that failed**
With Bluetooth headphones as the input, the first key press took 19 seconds and failed, and
every press after it answered that the engine could not be used. Two faults: the tap asked
for the format the device had before being started, and the app kept a failed recording as
a failed engine. Now `MicrophoneRun` is one engine for one recording and asks for no format,
`AudioRecorder` tries a failed start a second time, follows a device that changes
mid-recording, and is tested with a scripted device (13 tests); the app says a recording
did not start and forgets it. `docs/measurements.md` section 27. No headphones were
connected when this was written, so the original case has not been repeated.

**18b. Choosing the microphone** `area:app` **done, not tried with headphones on**
The system's input is whatever connected last, and headphones in call mode are a poor
microphone that takes seconds to wake and lowers the quality of whatever is playing through
them. The settings now offer every input device, kept by its Core Audio UID, defaulting to
the system's. It was not done by pointing `AVAudioEngine` at the device, as first planned:
the engine goes on building an aggregate of the system's default devices, which is the
slow part. `DeviceRun` reads the chosen device from Core Audio directly, and the log shows
no aggregate being made. 0.47 s to open, against 0.6 s or more. A chosen device that is missing
falls back to the system's. `docs/measurements.md` section 28.

**18c. Opening the microphone off the main thread** `area:app` **done, untested with a key**
`AudioRecorder.start()` was called on the main thread and returned when the device was
running: half a second on a display's USB microphone, 19 s the one time headphones were
measured. Nothing was drawn meanwhile, the indicator included. `begin` and `finish` now
do the same work on the recorder's own queue, in the order asked, so a key released
before the device opened ends what has not begun without any code for the case. The
indicator appears at once with grey bars and 麥克風啟動中…, and turns to the listening look
when the recorder answers. `docs/measurements.md` section 29.

**18d. The half second that is left** `area:app` **done, not yet tried with a key**
The microphone is no quicker for 18c: the wait is the device starting, and it is now on
screen where it used to be a frozen screen. Someone who speaks at the first sight of the
panel loses the start of the sentence. Opening the microphone when the key goes down, and
not when the hold is recognised, would have it listening by the time the panel appears.
The cost is the microphone light for every shortcut that uses right Command, in an app
whose promise is that it listens only when asked. The person using it decides.

Decided on 2026-12-19: yes, with a sound that says when to speak. The microphone opens
when right Command goes down alone and is closed again if the press was a tap or a
shortcut; nothing heard before the hold is certain is kept. A Bluetooth microphone is
not opened early. Both are settings, on by default. The first recording after a launch
also waited three seconds for the audio system, which is now woken at launch.
`docs/measurements.md` section 30. Tried with a key the same day: three dictations, each
listening 0 ms after the hold was understood.

**18e. Whisper loses text across pauses** `area:engine`
Found while measuring 18g. Five sentences run together into 40 s, and in two of 25 such
recordings Whisper wrote two thirds of what was said and stopped. A pause inside a
sentence also costs it commas, and in three of 25 at four seconds all punctuation.
Qwen3-ASR did none of this in 100 recordings. Not looked into: whether it is the
30-second window, the style prompt, or the first-token gate. Whisper was the default
engine when this was found and stopped being it the same day (13e), so this is now a
fault of the second engine. Section 34.

**18f. A long recording is joined with full stops** `area:core`
A recording over a minute is cut at quiet moments and each piece recognised alone, and
each piece ends in a full stop that is kept. The preview had the same fault and was
mended from the attempt that heard past the cut (18g); the final text has no such
attempt to ask. It would need the pieces to overlap. Dictations that long are made now, of
85 and 124 s on 2026-12-20, and one may be five minutes (18j), which is cut at least four
times. Section 34.

**18h. A full stop at the end of every hold** `area:rules` **done as a rule to ask for, not yet dictated with**
Qwen3-ASR and Whisper close whatever they are given with a full stop, so a thought said
in three holds of the key is three sentences. The built-in recogniser writes no full stop
at all, and the person using the app found its text broke less badly for it (section
43). `punctuation.final-full-stop` leaves the last full stop off a dictation and nothing
else, off until asked for as the hesitation rule is: the setting, `--enable-rule`, or
`enable:`. The setting was 句尾不加句號 and since 2026-12-26 is 句尾加句號, on until
changed, where **off** is the rule on (item 34b); what is saved kept its sense. Of 25 recordings through Qwen3-ASR, 24 ended in one and
none does with the rule, with no other character changed. Built at the person's word;
whether a full stop at the end of a hold is what they meant by a bad break has not been
answered, and a full stop at a pause inside a hold is not touched. Section 44.

**18k. Digits said one by one** `area:rules` **done as a rule to ask for, not yet dictated with**
An error code read aloud came out as ten Chinese numerals, which is how Qwen3-ASR writes
every digit; Whisper writes figures by itself. `numbers.spoken-digits` writes a run of
four or more of 零〇一二三四五六七八九 as figures, off until asked for as the two rules
above are: the setting 一串數字寫成阿拉伯數字, `--enable-rule`, or `enable:`. A stretch
with 十百千萬億兆 or 兩 in it or beside it is left whole, so is a run across 點 from a
number or touching a figure already written, and a dictionary term is never opened. Four is the person's choice, so that
一零一 and 二二八 stay. It needed one addition to a rule file, `translate`, a table from
a character to what it is written as, which a person's own rules may use. The 212
everyday sentences and the 25 recordings have no such run and are unchanged by it; what
it writes was seen on fifteen synthesised sentences. **Not settled, and the person has
not seen them:** counting is written too (倒數54321), so is a saying made only of digits
(七七八八 as 7788), and a number said in groups with marks between would have only its
long groups in figures. Section 53.

**18l. Quantities as figures** `area:rules`
二十三 to 23, 三百五十 to 350. Asked about with 18k and left out: it would have to tell
一百多, 萬一, 十分 and 一五一十 from numbers, which a pattern cannot. Whisper does it by
itself. Not planned.

**18i. The audio system took twelve seconds to answer, twice** `area:app`
`the audio system answered in 12605 ms` and `12125 ms` in the log, both at a launch
straight after another copy of the app was stopped; 803 ms at the launch between them.
Section 30 measured 2.8 s. A key held in those seconds waits. Not looked into.

**18j. How long one recording may be** `area:app` **done, no limit reached with it yet**
A recording ended by itself at two minutes with nothing said, and a person went on
speaking into a closed microphone. It is a setting now, 2 to 5 minutes, 2 until it is
changed. Two sounds and a countdown come 15 seconds before the end, a longer sound at it,
and the indicator says that what came after was not recorded. Five minutes lost nothing
with any engine and takes about eleven seconds to recognise with the default one. Section
48. Open: going on by itself into a second recording, which was not asked for.

**18g. A pause in the preview became a full stop** `area:core` **done**
Reported on 2026-12-19. The preview settles the beginning at a quiet moment, which is
where a person stops to think, and kept the full stop the engine closes every piece
with. The mark at the join is now the one the attempt before wrote when it heard both
sides. What is typed was never affected. Section 34.

**19. Permissions** `area:app` **done**
Microphone, Accessibility, Input Monitoring and posting events, each with the consequence of
its absence in the user's terms and a deep link to the right System Settings pane.
`sayingtype permissions` reports them, and the app asks for Accessibility at launch, because
that one cannot be granted in place and the answer only arrives on a later launch.

**20. Insert at the cursor** `area:app` **done, the paste not seen to arrive by anyone yet**
Accessibility write first, verified by reading the value back rather than trusting the API's
success return, because several applications accept the write and do nothing. Falls back to
pasteboard plus command-V, restoring the previous clipboard across all its types after a
delay, and skipping the restore if something else wrote to the clipboard meanwhile.

Changed on 2026-12-19, after a day's use: the paste no longer waits to be told where the
cursor is. An application that named no focused element was reported as having none and
got no paste at all, and that is every Electron application; an element that named no
subrole was refused as a possible password field. `TextInserter.plan` now refuses only a
field that says it is secure, or anything that does not say it is ordinary text while the
system's secure input is on, and pastes otherwise. 9 tests on the decision, a survey of
whatever is open with `SAYINGTYPE_FOCUS=1`, and a log line per insertion with the method,
the application and the element's role. `docs/measurements.md` section 29.

**21. Recording indicator** `area:app` **done, checked on screen, not yet seen by a person**
A non-activating `NSPanel` that returns false from `canBecomeKey`, ignores mouse events and
floats below the menu bar. All three together are what keep it from taking focus, which
would move the insertion point away from the application the user was typing into. Redrawn
in SwiftUI on 2026-12-18 (item 34): level bars, the words as they are said, a spinner while
the answer is worked out, and notices with a tone. `OnScreenTests` shows the real panel and
checks that the application in front stays in front. Seen by a person on 2026-12-19, who
reported white corners: the panel's shape is a mask image now and not a corner radius on a
layer, and the room for the words is a stated height, the panel having been 22 points too
short for every sentence. Both are held by tests, the first by a photograph of the real
panel. `docs/measurements.md` section 29.

**21a. A word when a sentence went in** `area:app` **done, not yet dictated with**
Asked for on 2026-12-19: the result panel put the sentence, what was heard, counts and
three buttons over the page after every sentence, when the sentence was already in the
page. A sentence that went in now gets one word in the indicator, 輸入成功 or 已貼上,
which rises as it fades and is gone inside a second. One that did not reach the cursor
gets the panel's short form: that it failed, that the history has it, and why. The
whole panel is still shown to whoever asks for the last sentence from the menu.
`docs/measurements.md` section 41. Open: whether 0.8 s is the right stay, and whether
the capsule should be as narrow as its word.

**21b. Nothing said is called a failure** `area:app` **done, not yet tried with a key**
Every engine reports silence by throwing, and the controller answered any error with
辨識失敗 in the indicator for three seconds. Until section 41 that notice was hidden in
the moment it was shown; after it a key held by accident said recognition had failed.
Now it says 沒有聽到內容 for a second and a half, whatever the setting, and the panel
with the reason is kept for a recording with no signal in it at all. The level that
counts as no signal went from 0.004 to 0.001, because a quiet room measured 0.0043.
`docs/measurements.md` section 45. Open: somebody who spoke too quietly to be heard
gets the same three words as somebody who said nothing, and only the log has the level.

**21c. An indicator to see through and to move** `area:app` **done, moved by the person who asked**
Asked for on 2026-12-20: translucent, and not fixed in one place. It is dragged with the
mouse and stays where it was put, as a share of the screen, and a slider in the settings
says how much shows through its background, the words staying as they are. Buttons show it,
to be moved, and put it back. Dragging it while dictating does not end the sentence.
`docs/measurements.md` section 47. Open: a click that lands on it no longer
reaches what is underneath. They have moved it and are content with it and with how much
shows through; whether that was during a dictation, with the sentence still going in, they
did not say. Not asked for and not built: not showing it at all.

**22. End-to-end in Cursor** `area:app` **needs a human**
Hold the key, speak, release, corrected Traditional Chinese appears at the cursor. Every
piece is written and the app runs, but the path has never been exercised against real
hardware. Build with `./Scripts/make-app.sh`, open it, hold right Command until the indicator
appears, speak, and let go.

---

## M4 — Modes, profiles, and what changed

**23. Raw, Correct and Polish mode selection** `area:app`
**24. Profile switching, including per-app defaults** `area:app` `area:rules`
**25. Show what changed, and let the user revert one edit** `area:app` **partly done**
A result panel now shows the corrected text, the recognised text when it differs, the number
of corrections and suggestions, and a Copy button, after every utterance. It is a
non-activating panel, so Copy works without moving the insertion point. The history window
(2026-12-19) lists each change the dictionary and the rules made to each sentence, with
the layer and, on hover, the category or rule; `docs/measurements.md` section 38. What
is still missing is taking a single edit back in a sentence that has already been typed
into another application.

**25b. Text a rule removed is not recorded** `area:core` **done**
A removed run left no segment, so nothing carried the edit: `--explain` said nothing
changed when two spaces were collapsed, the history window listed no change, and
`AnnotatedText.original` no longer reconstructed what was recognised. A run with no
text is now kept when it has an origin (2026-12-19), shown as `(removed)` and
`（去掉）`; `docs/measurements.md` section 40.
**25c. Hesitation sounds** `area:rules` **done as a rule to ask for, not yet dictated with**
A sound made while thinking is written by Qwen3-ASR as 嗯 or 哦 in a clause of its own
(section 39). `fillers.hesitation-clause` drops such a clause and is off until asked
for, in the settings, with `--enable-rule` or by `enable:` in a rule file of one's own
(2026-12-19, section 40). Measured on a synthetic hum only. What it does not reach: a
sound the engine joins to a clause, 那個 and 就是 as fillers, English "um", and another
voice in the room, for which the only measured help was a microphone nearer the mouth.
The first of those is reached since 2026-12-28 by `fillers.hesitation-inside`, off until
asked for like the other; `docs/measurements.md` section 70.
**25d. A word said twice while thinking** `area:rules` **done as a rule to ask for, not yet dictated with**
就是就是就是, 我我我不知道, 然後，然後我們: both sizes of Qwen3-ASR write them as said.
`fillers.repeated-word` writes such a word once (2026-12-28, asked for by the user for
the phone, where it and the two for 嗯 are always on, with no switch, and on
their phone since that afternoon). It is a list of words nobody doubles
on purpose, with the places where two words only meet left alone. A repeated verb,
選擇選擇, is not reached. On the Mac the switch that was there for 嗯 asks for all three
since the same day, at the user's word, and is called 去掉「嗯、呃」和重複的詞. Section 70.
**26. Accept or reject suggestions** `area:app` **partly done**
The result panel counts them. The history window shows each one, with a button that
makes it a taught word from then on (2026-12-19). It does not change the sentence
already typed, and a suggestion cannot be refused for good, so the same guess is shown
again next time.
The counterpart to never applying an uncertain match silently. Without this surface, those
matches are simply lost.
**27. Dictionary editing in the app** `area:dict` **partly done**
A word can be taught from the history window or with `sayingtype teach` (2026-12-19):
it becomes an alias in `added-in-app.yaml`, a file the app owns, and is in force from
the next sentence. Listing what was taught, removing a word, and adding a term with a
category or a condition are not there; the file is edited by hand for those.

**27a. A personal dictionary outside the repository** `area:dict` **done**
`~/Library/Application Support/SayingType/dictionary/`, merged last so it wins, readable only
by its owner. `sayingtype import-vocabulary` fills it from a flat list of terms and a list of
from/to corrections, and can be re-run. A hand-written file beside the imported one is never
overwritten. Context-bound corrections, which are regular expressions over the sentence, are
counted and not imported: they need a personal rules layer that does not exist yet.

That layer was built on 2026-12-19: `~/Library/Application Support/SayingType/rules/`,
applied after the shipped rules whatever the profile, and filled by the same import. A
file in it that cannot be used is left out and named, and dictation goes on. A rule now
edits only the characters it changes, so one written with its context works beside a
dictionary term. `docs/measurements.md` section 37.

**27h. A changed personal file should not need a restart** `area:app` **done, not yet tried by a person**
The pipeline was built once, at launch, and somebody trying a rule had to quit and
reopen to see it. The app now looks at the files of both folders before each sentence,
their sizes and dates (`PersonalFilesStamp`, 130 microseconds), and builds the pipeline
again when they differ (2026-12-19). `docs/measurements.md` section 42.

**27k. Fill the teaching form from a selection** `area:app`
The word that was wrong has to be typed or pasted into the form. Selecting it in the
sentence should be enough, which wants a text view that says what is selected.

**27i. A personal dictionary that does not parse stops dictation** `area:core` **done**
Rules are forgiven a broken file since 27a's second half; the dictionary is not. The
pipeline threw, the recording was lost, and the indicator was meant to say recognition
had failed (and never did; section 41). The same treatment now (2026-12-19): the file is
left out and named, with its folder, and the first sentence to go in afterwards says
so. Section 42.

**27j. A misspelled key in a dictionary entry is ignored** `area:dict` **done**
`not_preceded_by` for `notPrecededBy` loaded without complaint and the entry had no
condition, so it applied everywhere. A key that is not an entry's, and a `match` that
is neither of the two, now stop the file, and the message names the entry and offers
the key that was meant (2026-12-19). Section 42.

**27k. A sound-alike written in the wrong place** `area:dict` **done**
A term matched by sound, standing after an exact term whose written form is longer or
shorter than what was heard, was written at the place it had before the exact term was
written: 鼠疫去澳德賽 came out 《鼠疫《奧德賽》德賽, and with a term written shorter
the edit fell past the end, which threw and cost the sentence. In the resolver since
its first commit; found on 2026-12-27 while the phone's teaching screen was being
photographed. Both kinds are one list now, applied from the end. Section 58.

**21d. A sentence lost when correcting it fails** `area:app`
When the pipeline throws after the engine has answered, the app says 辨識失敗 and what
the engine wrote goes nowhere: not to the cursor, not to the history. It logged nothing
either, until 2026-12-27, when the kind of error began to be logged. What was
recognised should reach the history at least, as a sentence that did not reach the
cursor does, so that a fault in correcting costs the correction and not the sentence.
Not built: what the notice says, and whether the uncorrected text is typed, are a
person's to choose. Section 58.

**27b. Script conversion damages ordinary Traditional words** `area:core` **done**
Measured in section 22: 沉默 becomes 沈默, 干擾 becomes 乾擾. Dictionary terms are protected;
everything else is not. Needs real recordings to choose a rule, because the simple gate
breaks short Simplified sentences instead.

Done on 2026-12-19 with 25 recordings. The text is asked which script it is in, clause by
clause; Traditional text has only its Simplified-only characters converted; and a short
table of guards stops the changes Taiwan does not write. On the recordings conversion
now makes no wrong change with either engine, where it made 3 and 4. Section 31.

**27e. A table of phrases for Simplified text** `area:core` **done**
What 27b could not fix. An engine that writes Simplified leaves characters that are two
or three different Traditional ones, and ICU has no rule for most of the words they are
in: 重复 comes out 重復, 农历 農歷, 泡面 泡面, 干嘛 乾嘛. Of 714 everyday words, 52. It
needs phrases, and OpenCC's tables are Apache-2.0: data to bundle and a converter to
write over it. That is a sixth dependency, in a project that keeps the count low, so it
is the user's to decide. It matters only to someone using Qwen3-ASR, which is what the
user's own app is set to.

Decided on 2026-12-19: try it. OpenCC's two tables are bundled as data, unmodified, and
`PhraseTable` reads them; none of OpenCC's code. The table is not believed entirely: it
writes 平臺 and 傢俱, and it finds 影后 in 看完电影后. With what was measured stopped,
everyday words wrong fell from 99 of 714 to 55 and everyday sentences from 39 of 231 to
19, with none made worse. Text that is already Traditional is not looked up at all.
Section 33.

**27l. Conversion that knows where a word ends** `area:core` **done**
The user, on hearing that Qwen3-ASR writes Simplified, asked whether it could be mended.
The model cannot be asked for Traditional, and what converts it was measured on a much
larger text: 啓 for 啟 in every 開啟 and 啟動, 歌手錶演, 公司里, 農歷年, 很准. Of 252
sentences of the kind people say, 58 were wrong and 11 are, most of those a spelling that
is also Taiwan's. The system's word division settles what the phrases leave open, and
`TaiwanSpellings` holds the little that neither source has. Not yet dictated with.
Section 67.

**27f. A camel-case term heard as two words** `area:core`
A dictionary term matches whatever its capitals, and not when its spacing differs. Both
engines write a camel-case name as two words, and two of the twelve English terms in the
bench recordings were left wrong for it. A term with a capital inside it could also be
listed with spaces at those capitals, as the converted spellings are listed now. Not
every Latin term: `Together` must not be found in `to get her`. Section 32.

**27g. Spaces between Chinese and English** `area:core` **done**
One engine writes them and the other does not, and no rule makes them uniform. A rule
could add them or remove them; which is taste. Section 32.

Decided on 2026-12-19: add them, everywhere. Two rules in `rules/default.yaml`. A number
with no letter in it is left as heard, and a dictionary term is never opened. Section 35.

**27c. Score the built-in recogniser** `area:app` **done**
`sayingtype bench` cannot: a bare executable may not ask for speech recognition. The
commands are a library now, and the app started with `--command` runs the three that read
a recording, as itself: `./Scripts/as-app.sh bench --models apple-speech`. On the 25
recordings it is the quickest engine, 0.15 s, and the least accurate, 21.5% against
Qwen3-ASR's 15.4%, most of the difference in English words and figures. Scoring it found
that it lost all of a long dictation but the last sentence, which is mended.
`docs/measurements.md` section 43.

**27d. Which terms go in the decoder prompt** `area:core` **partly done**
The prompt holds about thirty terms and a personal dictionary holds hundreds. When they do
not all fit, terms with recorded misrecognitions now go first, most-misheard at the top.
Measured against real speech in section 24: the thirty misheard most often are rarely the
ones in the next sentence, and sending them bought nothing. Selection has to know what is on
screen before it is worth its cost to a Whisper decoder.

---

## M5 — Polish mode

**28. Ollama client** `area:core`
**29. Guarded prompt and output validation** `area:core`
Dictionary spans must survive verbatim, length must stay within bounds, and any violation
discards the model output and returns the Correct-mode result.
**29a. The system's own model in place of Ollama** `area:core` **tried, not decided**
Asked by the user on 2026-12-28: a very small model to tidy what was said. Apple's own
(`FoundationModels`) needs no download and no package, is on the phone as well, and took
0.27 s a sentence on this Mac. It mends 下禮拜三，不對，下禮拜四, which no rule can, and it
answered a dictated question instead of writing it. Length and dictionary spans are not
guard enough for that: what it takes out has to be looked at piece by piece. Section 70.

---

## Cross-cutting

**30. CI on macOS** `area:ci` **done, unverified**
`.github/workflows/ci.yml` builds, tests, lints and checks acceptance case 001 through the
CLI. It has never run, because there is no remote yet.
**31. `PRODUCT.md`, `ARCHITECTURE.md`, `ROADMAP.md`, `README.md`** `area:docs` **done**
**32. Decide the product name** `area:docs` **done**
SayingType. Modules, command and bundle renamed. The bundle identifier
`dev.sayingtype.SayingType` is still a placeholder and should be settled before anyone else
builds the app, because TCC grants are keyed to it.

**34. Move the interface to SwiftUI** `area:app` **done, not yet seen by a person**
Done 2026-12-18, in a new target, `SayingTypeInterface`: the indicator, the result panel
and a settings window, all SwiftUI inside AppKit windows. `AppSettings` holds every choice
and saves it; the menu shrank to what is wanted in passing. The indicator is still in a
non-activating panel, or showing it would take the insertion point away from the
application being typed into. Every screen can be drawn to a PNG and the real panels shown
and checked, both from the tests. `docs/measurements.md` section 28.

**34a. What the settings window does not have** `area:app`
A way to record a shortcut of one's own: the chords offered are a fixed list. Progress
while a model downloads (item 12): the status line says it is downloading and no more. The
history as a window. Launching at login. Polish mode, which is not offered because it is
not built.

**34b. Too many words in the settings** `area:app` **done, not yet seen by the person who asked**
The person using it said the settings had too many words in them and that things were
hard to find: ten explanations were in view as the window opened, one under nearly every
setting. Each is closed now until the ⓘ beside the setting's name is pressed, opens
under that setting, and is closed again the next time the window opens; nothing about
it is saved (`SettingsNotes`). The five warnings are not explanations and stay in view,
and the lines under each section are as they were. 句尾不加句號 is said the positive
way, 句尾加句號, on until changed: the switch shows what is saved turned round
(`AppSettings.endsWithFullStop`), so `rules.fullstop.drop`, the rule and a choice made
before all keep their sense, and the window's switch **off** is the rule **on**. With
keeping on the form was 1,786 points long and is 1,254. Nothing else was moved. One
explanation became a warning in the review, 目前的模型不夠快，說話時不會顯示文字: a
switch that is on and doing nothing is told, not looked for. Left where it was and
worth a look: the only place the window says how a recording begun with the mouse is
ended is now behind a mark. Nobody has pressed a mark with a mouse or a key, VoiceOver
has not been run, and the real window has not been opened with it. Section 55.

**35. Retire the SwiftPM toolchain workaround** `area:ci` **done**
Done 2026-12-16 with Xcode 27.3. `swift build` works unaided, so `Scripts/env.sh`,
`Scripts/bootstrap-toolchain.sh`, the one-off `Scripts/adopt-xcode.sh` and the mirror are
gone. `Scripts/test.sh` is plain `swift test` under Xcode and keeps its explicit plugin path
only for the Command Line Tools layout. `docs/measurements.md` section 23.
**33. Phonetic matching** `area:dict` **done**
Landed suggestion-first, behind per-entry opt-in and four further guards. The thresholds came
from a small set of measured pairs and should be revisited against real dictation once M4
gives suggestions somewhere to appear.

---

## Deliberately deferred

Retrieval-augmented dictionary selection, meeting transcription, conversation context, the
prompter and multi-model routing. Each has a seam in the design. None is built
until dictation itself is reliable.

---

## The phone

On the `ios` branch, in `iOS/`. The user asked for it on 2026-12-18 and said its shape on
2026-12-24. `docs/measurements.md` sections 51, 52, 54 and 56.

- [x] **P1. A first build that compiles and can be looked at.** The app with one button,
  the built-in recogniser and the shared pipeline; a keyboard that types the sentence the
  app left and tries whether it may listen. Builds for a device, signed by nobody; its
  screens were photographed in a simulator. 2026-12-25.
- [ ] **P2. On a phone.** The user chose a bundle identifier and gave their word for the
  certificate and the phone on 2026-12-25, and the build was signed with their free
  account from the command line and installed that day. A build opens for the seven days
  its two profiles last: the present ones until 2027-01-04, renewed on 2026-12-28, the
  second time that was done with days left (section 69). They tried the first build the day it was installed, by
  their account: `zh-TW` is recognised on the device, roughly right, for one sentence; a
  recording from the keyboard is refused when the audio engine starts, with the audio
  session's unspecified error, fourteen times of fourteen.
  The app and the keyboard do share the folder under a free account: a sentence left by
  the one was typed by the other six times of six. The recogniser does answer once the
  app has left the screen: 120 s of sound in 2.58 s, on 2026-12-26, section 56. Still
  to come: what it answers when the phone is locked in the middle of a sentence.
- [x] **P3. The keyboard's real shape.** Chosen and built on 2026-12-26: the app
  stands by behind a picture-in-picture window and the keyboard's one key asks it for
  a sentence. How it came to that follows. It may not listen, and the user finds
  貼上剛才那句 unnecessary, so as it stood the keyboard did nothing they wanted. On
  2026-12-25 they asked for the kind of keyboard that has a microphone key to be looked
  into before anything is built. Until they have chosen a shape, the keyboard and
  交給鍵盤 stay as they are. They chose a trip to the app for each sentence the same
  day, and a trial build showed the trip working on their phone: the key opens the app
  listening, the arrow is drawn, and the sentence is typed by itself on return. What the
  trial did not come to is a sentence recognised after the app has left the screen.
  Nothing of it is in the repository yet; section 52. **On 2026-12-26 they said the
  trip is not good**: they had pressed the app's button before the arrow, taking it for
  the way to finish, and asked why the microphone cannot be had where the keyboard is.
  The trial was stopped. If A is built, the screen the key opens has no button that
  looks like the way to finish, and the address listens only for a request the keyboard
  has just left. The same day they asked for the other shape to be tried: the app
  standing by behind a picture-in-picture window, with the microphone opened only
  while they speak. What was read, and a probe that ran in a simulator and is built
  for the phone and not installed, are in section 54. That evening the probe went onto
  their phone. **Its first form left the microphone open for two minutes after stop was
  pressed**, because the system took the window away when a record-only session went
  active and the probe obeyed a stop only with the window up. Mended within the hour,
  it typed two sentences in another app, 1.0 and 0.5 s after the stop, and the user
  said to build it. It is in the repository, with 貼上剛才那句, 試鍵盤錄音 and the
  app's 交給鍵盤 gone; section 56. What is left of it is P13 to P20.
- [ ] **P13. Standing by, tried by the person it is for.** What is in the repository
  ran on the user's phone on 2026-12-26. By their account the orange dot came on and
  the sentence was typed, with some words misheard; and with the window pushed off the
  edge of the screen the key still worked, and the dot went out after the stop; and
  when they left a note for the home screen or another app without pressing stop, the
  dot went out, nothing was typed, and the sentence was in the app's list. How many
  sentences, how many times and how many seconds were not reported. Still to be tried,
  each one a thing nothing has shown: several sentences in a row; the watch by itself,
  with no cancel arriving, since whether the cancel or the watch ended that recording
  cannot be told without a record; the window closed by hand while a sentence is being
  said; a recording to its limit; ten minutes with nothing said, which were five until
  2026-12-28; the phone locking
  itself in the middle of a sentence; music playing in another app, and Bluetooth
  headphones; the battery over an evening; another field of the same app tapped while a
  sentence is on its way, which nothing in the keyboard looks for. **Of the five minutes, as they then were, one thing has been
  seen, and it is probably no fault**: on 2026-12-27 the window was still up eleven
  minutes after it went up, switched on once and not touched by the user's account. The
  same pictures show that a sentence had been dictated that morning, and the count is
  from the last sentence; when it was said is not known (section 60). **That afternoon
  there was a fault, and it is mended here and not on the phone**: the system does not
  obey the app's call to end the window while another app is on the screen, so a window
  asked to go at 300 s went at 729 s, when the app was opened. Now one that has stayed
  has its picture taken away, which brought it down in under a second on a simulated
  iPad (section 64). Still to be seen on the phone: that window ending itself behind
  another app, and the next one showing its words.
- [ ] **P14. What was chosen for the user, each theirs to change.** The button carries
  no word, since the user said on 2026-12-26 that a microphone symbol is enough, and
  says what is happening by its colour, as the app's does (P21). One press begins and
  one ends. Standing by ends after ten minutes with no sentence, the user's own figure
  of 2026-12-28 where five had been chosen for them. A recording the key
  began has the app's limit of two minutes, and the clock under the button is the
  app's, with that limit. When the app is not standing by the button makes a trip to
  the app and back (P23); where no trip can be made it is
  grey, and a line under it says why. Chosen in P21 and theirs to
  change: the three marks ， 。 ？, a delete that repeats ten times a second and stops
  by itself after ten seconds, a light tap when the button turns red, and what each
  line under the button says.
- [ ] **P15. A sentence that did not reach its field is in the app and can only be
  copied.** When the keyboard has gone, or the sentence came later than it waits (6 s,
  or as long as the app says the smaller model may take, 30 s at the most), it is on
  the app's list and nothing carries it to a keyboard: 交給鍵盤 went with the key it
  needed. Whether 複製 is enough is the user's to say after using it.
- [ ] **P16. Before anybody else is given this: what Apple makes of the window.** It
  shows no film and is held up so that the app may be asked to listen. Nothing here
  has been before App Review, and of the products that do the same only what they say
  of themselves was read. It decides nothing for a build on one's own phone. **And
  since P23 the window is begun without a tap in the app**, for a press of the
  keyboard's button, where Apple's page on a player of one's own says "Only begin PiP
  playback in response to user interaction and never programmatically. The App Store
  review team rejects apps that fail to follow this requirement." P23 also uses two
  things Apple has not published, which the user chose knowing the store may refuse
  them.
- [ ] **P17. A stop that cannot be removed is not obeyed.** `KeySignal.take` answers
  `.stuck` without saying what the request was, so the app does nothing, and a stop
  waits for the watch: the keyboard stops saying it is there at most 6 s after its
  stop and the app ends the recording 3 s after that, about nine seconds of open
  microphone that nobody asked for. A start that is stuck must stay unobeyed, or it
  would be obeyed at every look. A stop or a cancel is safe to obey unremoved, once
  for its identifier: obeyed again it would end the next recording too. Found in
  review on 2026-12-26 and not seen to happen; the folder is the app's own.
- [ ] **P18. A recognition that fails off the screen holds the key, and the line gives
  the wrong reason.** `Absence` keeps the sound for the app's return, and the phase
  stays `recognising` until somebody opens the app. A press meanwhile is refused as
  busy, the keyboard is told nothing about its own press, and after 2 s it says that
  SayingType 沒有回應 and to switch on 鍵盤待命, which is on. Going to the app does
  mend it, because the sound is recognised again there, but not for the reason given.
  Since P21 the line says 沒有回應 and 到 SayingType 看看, which is what mends it;
  why is still not said.
  The app's state could say that a sentence waits in the app, and the line say that.
  Found in review on 2026-12-26.
- [ ] **P19. The app in front going inactive is taken for leaving the field.** The
  keyboard sends its cancel on `NSExtensionHostWillResignActive`, which by what it is
  documented to mean also comes when Control Centre or a notification's banner is
  pulled down over the app being typed in. Each ends the sentence being said and
  keeps it in the app, untyped. It fails closed, which is the right way round for a
  microphone, and it may annoy; a phone will say how often. If it does, the cancel
  could wait for the host to enter the background, or a moment to see whether it
  becomes active again, with the watch's three seconds as the bound either way.
  Found in review on 2026-12-26; not seen on a phone.
- [ ] **P20. The window is larger than the user wants.** They asked on 2026-12-26
  whether it need be so large. Read from AVKit's headers and not tried: a window of
  drawn frames gives the app no say over its size, only the shape of its picture, which
  is 480 by 180; the app is told the size and cannot choose it; the one say an app is
  given, `preferredContentSize`, is for the video-call kind, which is not built.
  Section 56 has the three places. By Apple's guide to the iPhone a person can pinch
  the window smaller and push it off the left or right edge; the user pushed it off
  the edge that night and the key still worked. Whether a flatter or a narrower
  picture is given a smaller window would be an experiment on their phone, to be asked
  first.
- [ ] **P21. The keyboard's new look: a round button in the middle.** The user's word
  on 2026-12-27, 「我覺得鍵盤的這個 UI 也可以改進一下。」, and of two drawings 「選中間
  大圓鈕那個，做好給我看 可以的話，可以跟 UI 的顏色一樣。」 **Built, and on
  their phone since 2026-12-28, where they dictated with it.** Of the tap when it turns
  red and of the held delete they have said nothing. Three columns in the same
  216 points: ， 。 ？ on the left, the button, and a delete, a space and a return on
  the right; the globe goes under the three marks on a phone where the system draws
  none. **The button is the app's own**: which of four faces it shows is `ButtonFace`,
  and `iOS/Shared/RoundFace.swift`, which both programs compile, draws it. Accent
  with a microphone when a press begins, grey with one when the app is not standing
  by, grey with a spinner while the microphone is asked for and while the sentence is
  on its way, and red with a stop and a pale ring only while the app says it is
  listening. **It used to turn red at the press**, before the microphone was open.
  Under it is one place: the time while the app listens, in the app's form and
  counted from when the keyboard saw the app say so, and otherwise the remark, each
  cut to two short lines (`KeyWords`, held to their width by a test). **A delete held
  down goes on deleting**, one character every tenth of a second after half a second
  and never a word, and stops at the lift, at a cancelled touch, when the keyboard
  goes or the app it is in leaves the front, and by itself after ten seconds
  (`HeldDelete`). **Open, and only a phone can say**: whether the light tap at
  turning red is felt at all, which the keyboard makes because the system plays none
  for an app that is not in front, and of which Apple's pages say only that the
  recording program's own session decides whether taps play while it records, which
  the app's has allowed since its first build; what the delete does under a finger; and VoiceOver
  itself, which was not heard. **What a simulator could say**: a test that presses
  keys, run from a scratch copy of the project and kept out of the repository,
  typed the three marks and a space, saw one tap of the delete take one character, a
  hold of two seconds take fifteen and nothing more after the lift, a hold shorter
  than the half second take one, and a hold of thirteen seconds take 95 of 112 and
  stop, where a delete with no bound would have taken them all. It read every key's
  name, and the button's name and value in each of its states, as a screen reader is
  told them. It never pressed the round button.
- [ ] **P22. The ring round the keyboard's button moves with the voice.** The user's
  word on 2026-12-28, the day the round button reached their phone: 「我覺得中間在錄製
  的時候可以做一個動畫，就是讓那個外圈能夠去浮動，我才知道是不是有在講話。」 **Built
  and filmed in a simulator, and on their phone since 16:24 that day, where it moves:
  「動起來的樣子還可以啊」, after a first round, with more to come.** So the bytes do cross
  between the two programs on a phone. While the app listens for the keyboard
  it says how loud the voice is, the loudest sample of each twentieth of a second and
  the moment it was read, a number and never sound, and only then. **It crosses in
  eight bytes of a file in the folder the two share, which both map into their
  memory** (`LoudnessLine`): what the app is doing crosses in a file written whole,
  which is wrong for twenty times a second. The state of a Darwin notification would
  carry sixty-four bits with no file, and was not used because any program on the
  phone could read it, and so learn when and how loudly somebody speaks, or write it
  and move the ring with nobody speaking. The file is made anew for every recording,
  never cut short under a program that has it mapped, says nothing and is removed at
  every way a recording ends, and is not locked with the phone, since a locked file
  would be taken from under a program that maps it. **How far out the ring stands is
  `VoiceRing`'s to say**, a value with tests: nothing under a floor, all the way at
  `full`, decibels between; out in 0.04 s and back in 0.15 s; **a number the app has
  not renewed for a quarter of a second counts as silence**, so a ring never stands
  wide because the app was stopped; and a reading of exactly nothing straight after
  one with sound is passed over for 0.12 s, because the recorder answers 0 when it is
  asked twice within one piece of sound, which is about two readings in five. The
  ring is 122 points across at rest and 146 at its widest, round a button of 112, and
  the narrowest phone has 152 between its columns of keys (`KeyboardRoom`). **One
  ring**: a second, fainter one following the first was drawn and not kept, since in
  twelve points of room it read as a smeared edge and was still out when the voice
  had stopped. With Reduce Motion on it keeps one size, 138, and has more colour when
  the person is heard. On a dark keyboard it has more colour throughout, which makes
  the ring that P21 photographed dark a little stronger. The keyboard maps the bytes
  and runs the screen's clock only while the app says it is listening for it: in a
  simulator its program used no processor time with nobody recording, about 1% of
  one core listening to a quiet room and about 6% with a voice, a debug build on a
  Mac. A film of a simulator, fed the loudness of `Tests/Fixtures/audio`'s first
  sentence as the phone's recorder and the app's clock would say it, was measured
  frame by frame against what `VoiceRing` says for the same numbers: a fifth of a
  point apart, and at rest exactly where it says rest. **Guesses, and only a phone
  can say**: the floor, 0.01, is somewhat over a quiet room as one Mac's display
  microphone heard it (section 45), and `full`, 0.25, is a guess at a voice at arm's
  length; a ring that moves when nobody speaks, or hardly moves for an ordinary voice,
  means one of them is wrong for the phone. **Also only a phone**:
  how long after a sound the ring moves, which is the
  microphone's piece of sound, asked for as 85 ms, then at most 0.05 s of the app's
  clock, then a frame, so some 0.1 s as a rule and perhaps 0.18 s at the worst; and
  how the app's own bars look, which read the same 0 two times in five and have
  nothing that passes it over. The synthetic voice is evenly loud, so in the film the
  ring stands out through a phrase and comes back in the pauses; a person's voice
  varies more.
- [ ] **P23. A press with the app not standing by: to the app, listening at once, and
  back by itself.** The user's word on 2026-12-28: 「當沒有待命的時候，能不能自己切到
  APP 上，然後再切回來到原本的畫面，並且開始可以錄製聲音。」 They were told it rests on
  two things Apple has not published, that it may stop working with an update of iOS,
  that the App Store may refuse it, and that the app learns which app they were in,
  uses it only to go back and neither keeps nor sends it; and chose it: 「就照第一個做
  吧」. **Built, tested as values and run in two simulators; on the user's phone since
  2026-12-29, where no press has been reported yet** (section 71). The keyboard
  leaves a request and opens the app by its address, which
  means nothing by itself; the app asks for the microphone first, the window once it
  listens, and goes back when both are there and it knows where to: by the other
  app's identifier, and if that is missing or not obeyed within 0.7 s, by an address
  for the four apps that have one that only brings them forward. The keyboard that
  comes up takes the recording, and a press ends it and types the sentence. After it
  the app is standing by. **When anything is missing, refused or slow the app stays
  in front, still recording**, with 從螢幕底部往右滑，回到原本的 app and a small 取消
  that keeps the sentence: no button there looks like the way to finish, which is what
  went wrong in P3's trial. All of it is over 4.4 s after it began at the most.
  **What only the phone can say, and 測試資訊 was made to show in one screenshot**:
  whether the window goes up with no tap in the app while the microphone is open;
  whether the system names the other app on iOS 27.3 with a process number that is
  the keyboard's, since a name is believed only by its number and in a simulator the
  record named nobody; whether the call by identifier is obeyed; and how long each
  step took. If the record gives no number there, every trip ends with the app in
  front, and what to do about that is decided then. **Costs, the first told to the
  user on 2026-12-28**:
  - **A trip from a place that closes when it is left closes it**: Spotlight, a share
    sheet, a notification's reply, and what was typed there is lost. Other projects
    refuse the trip there by something that runs as the keyboard's program loads and
    replaces a method of UIKit's; the reviewing session decided against that, since a
    keyboard that crashes is worse than a trip that should not have been made.
  - A browser is reported to come back with its field not in use, so the person
    touches it again; the keyboard is given eight seconds to come up for that.
  - The head of the sentence. The microphone listens about a quarter of a second
    after the app is in front, and the app has to be started first when it was not
    running: 1.9 s after the press in a simulator, 0.8 s when it was running.
  - A first press whose app takes more than 3 s to start begins nothing, and the
    ordinary screen shows; the second press finds the app running.
  - On a simulated iPad the keyboard took the recording and half a second later lost
    its view and cancelled, the sentence kept in the app. Not seen on a simulated
    iPhone and not mended; taking a recording only at the second look would mend it.
  - Notes' address is known by repute alone, and none of the four was tried on a
    phone. Messages' is `ichat://` and not `sms:`, which opened a new message over
    the list in a simulator.
  - Apple's sentence about beginning such a window only at a person's action (P16).
  Theirs to change: ten minutes; the line's words; whether a trip is made at all, for
  which there is no switch.
- [ ] **P4. Before the system's question about speech recognition, say what it will say.**
  Its own words are that the sound is sent to Apple, and ours, under them, say it is not.
- [ ] **P10. Should what is copied stay on the phone?** A question for the user. 複製
  puts the sentence on the system's pasteboard, and with Universal Clipboard on, the
  system carries it to their other devices through Apple. That may be what is wanted:
  speak on the phone, paste on the Mac. `UIPasteboard`'s `localOnly` keeps it on the
  phone. Until it is answered the copy is the system's ordinary one, and the README says
  that what is copied is the one thing that may leave.
- [ ] **P11. A sentence in hand when the system ends the app.** Leaving the screen no
  longer loses one: time is asked for, and a failure after an absence is tried again
  from memory. An app ended while away still loses it. Keeping the sound on disk until
  the engine has answered would mend that, and is a thing to ask the user before doing.
- [ ] **P12. Read the phone's log without a password.** `log collect` from a connected
  phone needs root. Until there is another way, a fault on the phone is found by what
  the person reads out from the screen. One other way was found in the trial of section
  52: a file a program writes under `Library/Caches` of the shared container can be
  copied to the Mac with `devicectl device copy from`, where the folder the sentence
  waits in cannot. A record kept there on purpose, of times and codes and no words, is
  a thing to ask the user before building. The trial's record wrote a line whenever the
  keyboard came up, in any app; a record that is kept must not, or it is a diary of
  when the person typed. What was built on 2026-12-26 keeps no record: the system log
  only. **The trial builds' own record, times and codes and no word, is still in the
  shared container on the one phone they ran on**, until that file is removed or the
  app is deleted from it.
- [ ] **P5. Settings**: the profile, the limit, the two rules that wait to be asked for.
- [ ] **P6. One's own dictionary and rules on the phone.** The user's word on 2026-12-27
  was 「先做字典，再往手機上試 Whisper」, and then, of three ways for the files to get there,
  「好，照這個順序做，手機接上了」: copied over the cable, taught in the app, imported from the Files
  app. Section 59. **The first is done**: the Mac's three dictionary files and two rule
  files are in the app's container on the phone, read back identical; whether the app
  read them the user has not said. **The second is built and on the phone since
  2026-12-27**: 教它一個詞 from a sentence, with the wrong word selected in it, 教過的詞 to take
  one back, the files read again before every sentence, and 測試資訊 saying how much is in
  force. It ran in a simulator, from launch arguments; on the phone the user taught a
  word with it the day it went on, 「找到了，可以教，句子有改對」, and said nothing of the list, of
  taking a word back or of the counts. Before it went on, the files were copied once
  more, so that the Mac's taught words and the phone's are two files (section 59): that
  layout was shown on the Mac, on the user's own files, to give the same dictionary. **A
  copy to this container is never made with removal**, which empties all of it.
  `Scripts/phone-dictionary.sh` stages that layout and, asked, copies it and reads it
  back; it has no way to remove, and its copy has been run on invented files against a
  stand-in for the phone, never against a phone. **The third, the import, is not
  begun.** Not in any of it: rules written on the phone,
  changing how a term itself is written, lessons going back to the Mac. The dictionary
  stays in the phone's backups, by the user's word. **A dictionary there reaches
  recognition as well as correction**: the app hands the dictionary's terms to the
  built-in recogniser (`DictationModel` makes the context from the pipeline's
  dictionary, and `AppleSpeechEngine` sets them as `contextualStrings`). What that is
  worth is not known: on the Mac's 25 recordings thirty terms changed nothing, 22.1% and
  21.5% with them and without (section 43). The correction is the part that is sure.
- [ ] **P7. A better engine on the phone: which, if any.** The user's word on 2026-12-26
  was 「先量引擎」, after some words were misheard. It was read and measured on the Mac
  that night, section 57, and tried on their phone the next morning, on their word for
  that one trial, section 60. **A design of the 0.6B in the app is written, outside
  the repository; its step 0, a measurement on the phone, passed its line on 2026-12-27
  (section 63), and that evening the user said 「要」 to building it on the Mac and in a
  simulator. Nothing goes on their phone without being asked again, and the download is
  not part of it yet.**
  What stands:
  - **Qwen3-ASR as the Mac runs it** cannot be counted on with the app off the screen:
    Apple's documentation refuses the graphics processor to an app that is not in front
    and states no exception for a window, and MLX on the processor took 140 s for a 6 s
    sentence on the Mac. The 1.7B does not fit in what the phone gives the app either.
  - **Whisper's 626 MB model on the processor alone is dropped**: 7.4 to 8.3 s a
    sentence behind the window, 6.3 to 7.4 s in front.
  - **The same model on the Neural Engine recognised behind the window in 2.0 to 2.7 s,
    with no entitlement**, where Apple's notes for iOS 27 say one is needed, and wrote
    what the Mac writes. The first load took 90 s; Core ML kept 2 GB beside the model's
    627 MB; the app is given 3375 MB in front and behind alike, and the Neural Engine
    takes 1.1 GB of it while it works.
  - One empty Metal command buffer behind the window completed and was not refused,
    which says little about MLX: it had no work in it.

  **All of that is one run, on three invented sentences in a generated voice.** Two
  things could follow, each written out in section 60 with what it costs and what is
  not known. Whisper on the Neural Engine in the app, not begun: about three characters
  in a hundred fewer wrong than the Mac's built-in recogniser on the 25 recordings, and
  full stops, for about a second and a half more to wait after each sentence, 2.7 GB on
  the phone, and an allowance that Apple's notes say is not there. Or a trial of whether
  Qwen3-ASR's 0.6B can recognise behind the window, which the user chose on 2026-12-27,
  its first part only, on the Mac.

  **That first part is done, section 61.** The 0.6B at 8 bits, 1.01 GB, loads in
  `Qwen3ASREngine` as it stands. On the 25 recordings, all run the same day: 17.6% as
  recognised and 17.0% corrected, against 19.2% and 18.6% for Whisper's 626 MB model,
  22.1% and 21.5% for the Mac's built-in recogniser, and 16.4% and 15.4% for the 1.7B;
  0.11 s a sentence, where Whisper took 1.12 s. Its peak footprint on the Mac is 1.8 to
  2.8 GB, under the phone's 3375 MB; the 1.7B's is over it. It passed the line drawn
  before measuring, so the second part is worth asking for: a trial build on the phone,
  a buffer with work in it, MLX multiplying, then the model, in front and behind the
  window.

  **The second part was made that afternoon, section 62**, on the user's word for a
  trial build, one install and its run, and a second run of the same build. Behind the
  window, 2 s, two minutes and four minutes after the app left the screen, a buffer
  with work in it completed with the right answer, MLX multiplied right, and the 5.9 s
  sentence took 0.47 to 0.76 s and came out as the Mac writes it. The app held 1767 MB
  at the most of its 3375. Every part of the line drawn beforehand was met, on invented
  sentences in a generated voice, and the repository's build is back on the phone.
  Asked what next, the user's words were 「可以，先寫設計給我看」. **A design is written,
  outside the repository, and nothing is built.** Not known, and the design has to live
  with it: a refusal was never seen, nothing longer than 20 s was run on the phone, and
  Apple's page still refuses the graphics processor to an app in the background. The
  same trial saw the window asked to go at 300 s and reported gone at 729 s, which was a
  fault and is mended (section 64, P13). A Qwen3-ASR made for the Neural Engine exists
  in other people's conversions; it would be an engine written anew.

  **The design's step 0 was measured the same afternoon, section 63**, on the user's
  word for a measurement build with their 25 recordings inside it, one install and one
  run. On the phone, corrected, the 0.6B had 86 characters wrong of 506 and the
  built-in recogniser as the app asks it had 109, and all 25 were answered: 23 fewer,
  over the line of 15 drawn beforehand. By recording it was better in 12, worse in 4
  and the same in 9, and resampling the 25 puts the 23 anywhere from 4 to 43, so which
  is better is fairly firm and by how much is not. The 0.6B had the Mac's count in
  every recording, the built-in recogniser came to the Mac's totals, and the terms the
  app gives it as hints changed no count. 0.46 s a sentence against 0.18 s. A
  recording of 30 s in one piece took 2.26 s and left the app 1631 MB at its lowest,
  one of a minute 5.02 s and 1065 MB, so the design cuts at 30 s. Read sentences, one
  voice, the Mac's microphone, the app in front, one run. The repository's build is
  back on the phone. Passing the line was a question to the user and not a build.
  They asked whether the two together would do
  better. Little: the better version at every place where they differ would leave 75
  wrong in place of 86, nothing here can tell which that is, and 47 are wrong the same
  way in both.

  **Step 1, the engine, is done on the Mac, 2026-12-27, section 65.** An error of MLX's
  in a decode is thrown and the next sentence is right, the model can be let go, the
  longest piece is a parameter, and an engine can be made not to download, which the
  phone's will be.

  **Step 3, what the app decides, is done the same evening**, as values with tests
  (`ModelUse`, `PhoneSettings`) that nothing in the app uses yet: which recogniser, when
  the model is loaded and let go, how long it is waited for before the built-in one
  writes the sentence, and how long a keyboard waits for the two together (19.5 s for a
  recording of two minutes, where it was 6). Chosen and not measured, so to be looked at
  on the phone: 2600 MB left before the model is loaded, two seconds for a decode to
  answer that it was called off, and two late ones running before it is given up.

  **Step 4, the app in a simulator, is done the same night, section 66**: a row 辨識 and
  its sheet, 句尾加句號, the licences, and `ModelRunner`, which carries out what step 3
  decides. Something stands in for the model there, because MLX does not run in a
  simulator, so the sixteen lines that ask the real one have been compiled and never
  run.

  **What had to be there before a model is put on any phone is done too, section 68**: the
  five files held to their sizes and SHA-256 before the model can be chosen, a load that
  ended the app not begun again by itself, 刪掉模型, and the models folder marked as not
  for backup. `Scripts/phone-model.sh` carries the files over the cable.

  **On their phone since the evening of 2026-12-27, section 69**, on their word for the
  install, the gigabyte copied and new signing profiles from Apple. It wrote a sentence of
  theirs as they had said it, and a message they dictated with the key in another app. Some
  days of use come next, and the download in the app is built only if it is worth keeping
  after that. To look at in those days: how long a sentence takes and how much memory is
  left to the app, which 測試資訊 says; whether the system ends the app more often for the
  memory it holds; and whether a mark opens under a finger.
- [ ] **P8. A recording that goes on when the way in changes**, as the Mac's does. It
  ends there now, with what was heard.
- [x] **P9. An icon.** The iOS set of the user's logo pack of 2026-12-27, as it came, in
  `iOS/App/Assets.xcassets`. Seen on a simulator's Home Screen; on the phone with the
  build of 2026-12-27, where nobody has said how it looks. The dark and tinted forms
  have not been looked at on a Home Screen.
