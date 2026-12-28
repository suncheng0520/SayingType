# SayingType

A local-first dictation tool for Apple Silicon Macs. You hold a key, speak, and release.
Your speech is recognised on the machine, corrected, and written in Traditional Chinese
(Taiwan) at the cursor of whatever application you were already typing in.

This document says what the product is, who it is for, and what it refuses to do.
`ARCHITECTURE.md` covers how it works.

## The problem

Dictation tools fail in two directions, and both failures land on the same person.

The first failure is recognition. Speak a sentence with a book title, a philosopher's name,
a library you use daily, and the recogniser returns something adjacent. On this project's
own test audio, a small Whisper model heard `奧德賽` as `奥德塞` and `卡繆` as `卡妙`, and
returned `Alema` for `Ollama` and `Comfy UI` for `ComfyUI`. Every one of those words was
load-bearing. The filler around them came back fine.

The second failure is the correction. Many tools now pass the transcript through a language
model to "clean it up". It fixes the commas, and on the way it also smooths your sentence,
supplies the author you did not mention, and states your opinion more fluently than you
stated it. The text reads better and is no longer yours. Now you have to reread every line
to find what the machine decided for you, which costs more than fixing the commas yourself.

The words the recogniser gets wrong are the words that carry your meaning. The phrasing a
model improves is the phrasing you were trying to capture. A dictation tool has to fix the
first without touching the second.

## The principle

**Don't rewrite me. Understand me.**

What you said is what gets written. The system fixes recognition errors, proper nouns,
punctuation and formatting. It does not improve your phrasing, add information, reorder your
argument, or restyle your voice, unless you explicitly turn on Polish mode.

The project's first acceptance case, `Tests/Fixtures/acceptance/001-books-and-concepts.yaml`,
shows what that rules out. The first line is what you said, the second is what gets written.

```
我昨天讀奧德賽跟鼠疫，我覺得卡繆對荒謬的處理跟異鄉人有點不同。
我昨天讀《奧德賽》和《鼠疫》，我覺得卡繆對「荒謬」的處理跟《異鄉人》有點不同。
```

Three book titles gained their brackets. The concept gained corner brackets. Nothing else
moved. The fixture also declares a list of strings that must not appear in the output:
`卡夫卡`, `沙特`, `存在主義`, `法國`, `1942`. The pipeline is forbidden from adding the
author of a work, the year it was published, or the movement it belongs to. You did not say
those things.

Look at the two `跟` in that sentence. The first becomes `和`. The second stays. A rule
that replaces `跟` with `和` everywhere looks like tidying and is actually an opinion about
your sentence, because the second `跟` joins a verb phrase to a title rather than two items
in a list. The rule that fires here is structural: it applies only when `跟` sits between
two book titles. This is why the system carries text with its provenance attached rather
than a plain string.

A second case, `002-asr-phonetic-errors.yaml`, is taken verbatim from a real recognition
run. Its expected output leaves `獨` as `獨` even though the speaker said `讀`: no
dictionary entry covers that verb, and guessing at a correction would be rewriting you.

Underneath, the layer priority is fixed: **Dictionary > Rule Engine > LLM**. A deterministic
layer can be explained, reverted precisely and tested. A probabilistic one cannot. So the
deterministic layers get authority and the model gets what is left. If a later layer alters
what an earlier one decided, its change is discarded.

## Who it is for

Someone who writes in Traditional Chinese, mixes English technical terms into it without
thinking about it, and has a vocabulary of their own: the books they read, the people they
cite, the tools they use, the project they are in the middle of. Someone who would rather
teach a tool five hundred words once than correct the same five every day, and who wants
the recording, the model and the text to stay on their own machine.

If you want a tool that turns rough speech into polished prose, this is not it.

## The three modes

Mode is how much the system may change. It is independent of profile, which is which rules
apply.

| Mode | May change | Must never |
|---|---|---|
| Raw | script normalisation only | anything else |
| Correct | dictionary substitutions, rules, punctuation, script | call a model, reword, add content |
| Polish | everything Correct does, plus local model cleanup | drop or contradict your content |

**Correct mode is the product.** It never makes a network call, never loads a language
model, and produces identical output for identical input on any machine. Everything the
principle promises is a property of Correct mode. Raw shows what the recogniser heard.
Polish, when it is built, will be guarded: if a dictionary term does not survive the model
verbatim, or the length moves outside a bounded ratio, its output is discarded and Correct
mode's result stands.

## The dictionary

The dictionary is a list of the words you care about, in plain YAML files you can edit.
Each entry holds the form that should be written, plus the forms you might say or that the
recogniser might mishear.

It does two jobs, and the less obvious one matters more. After recognition it substitutes
canonical forms for aliases. Before recognition it tells the recogniser which words to
expect. The second job is why the dictionary pays back more than anything else here.

Measured on this project's fixtures with `openai_whisper-small`, where the dictionary is small
enough to send to the recogniser whole. With a personal dictionary of several hundred terms
only a fraction fits, each term costs time on every sentence, and on a real voice the
fraction that fit bought nothing measurable. So by default neither engine is sent terms.
Whisper pays for each one on every sentence and is sent a style sentence instead. Qwen3-ASR
takes them for almost nothing, and on the same recordings they still changed nothing, while
over silence it wrote the whole list out. Which terms to send, and when, is unsolved. See
`docs/measurements.md` sections 24 and 25.

```
truth            我昨天讀奧德賽跟鼠疫，我覺得卡繆對荒謬的處理跟異鄉人有點不同。
no prompt        我昨天讀奥德塞跟蜀翼,我覺得卡妙對荒謬的處理,跟異鄉人有點不同。
with vocabulary  我昨天讀奧德賽跟鼠疫,我覺得卡繆對荒謬的處理,跟異鄉人有點不同。

truth            我在用 Ollama 跑本地模型，也試過 WhisperKit 跟 ComfyUI。
no prompt        我在用Alema跑本地模型,也是過Whisper, Fit跟Comfy UI。
with vocabulary  我在用Ollama跑本地模型,也是過WhisperKit跟ComfyUI。
```

With your own terms fed to the recogniser, every proper noun came back intact. What is left
for the pipeline to fix is formatting: half-width commas, the missing `《》` and `「」`,
and spacing. Full numbers are in `docs/measurements.md`.

One more result from the same run, worth knowing before you go shopping for a bigger
model: a 146 MB model with your vocabulary supplied beat a 627 MB model without it, and
loaded in 11 seconds against 139. Your dictionary is worth more than model size.

Entries declare how aggressively they may be matched. `exact` is the default and
substitutes only on a verbatim hit. `phonetic` also allows a sound-based match, and is for
distinctive multi-syllable terms only. `鼠疫` is marked `exact` on purpose: it sounds like
`數億` and `樹葉`, and rewriting on sound alone would change what you said. Uncertain
matches are offered as suggestions, not written into your text.

## Profiles

A profile decides which rules apply on top of the always-on defaults. There are four:
`default`, `writing`, `coding`, `chat`.

The concrete difference between writing and coding is punctuation width. In writing,
half-width punctuation between Chinese characters becomes full-width, and `跟` between two
book titles becomes `和`. In coding, the punctuation rules are switched
off, because `，` and `。` are syntax errors in every language you are likely to dictate
into. Chat sits close to the default but leaves sentence-final periods alone, since a
trailing full stop reads as curt in Chinese chat.

## Privacy

Recognition runs on your machine, using Core ML on Apple Silicon. Correct mode makes no
network call at all: it is a dictionary lookup and a set of text rules.

Two qualifications. Models are downloaded once from a model repository and cached
locally; after that, recognition is offline. Polish mode will run a language model through
Ollama, which is still your machine, but a model is not a rule, which is why that mode is
opt-in and guarded.

No account, no telemetry, no cloud recogniser. MIT licensed, and every dependency is MIT or
Apache-2.0.

## What it will not do

- Improve your writing. Correct mode has no model in it, by design.
- Add context you did not supply, including authors, dates and definitions.
- Remove a word you chose, including fillers, unless you ask. One setting, off until you
  switch it on, leaves out 嗯 and 呃, the sounds of thinking that a recogniser writes down,
  and writes once a word said again while looking for the next. It keeps 嗯 said alone and
  the words Chinese doubles on purpose, and the history window shows each one it left out.
- Silently apply a match it is not sure about.
- Send your audio or your text anywhere.
- Ship on the Mac App Store. Inserting text into other applications needs Accessibility,
  which App Sandbox forbids. Distribution will be direct download or a Homebrew cask.

Out of scope for now, some with a seam reserved and some deliberately without: meeting
transcription, retrieval over your notes, conversation context, multi-model routing, a
real-time prompter.

## Status, as of 2026-12-16

Working today:

- The text pipeline: script normalisation, dictionary resolution, rule engine, in
  Raw and Correct modes.
- Recognition by Qwen3-ASR on MLX, the default: as accurate as Whisper on the one voice
  measured, four times quicker, and unmoved by a pause.
- A second recogniser, Whisper's large-v3-turbo through WhisperKit, with dictionary
  vocabulary fed to the decoder when asked.
- A command line tool. `sayingtype correct "..."` runs the text pipeline with no audio, and
  `--explain` prints every change and the layer that made it. `sayingtype transcribe
  file.wav` runs an audio file through the whole pipeline.
- Phonetic matching for entries marked `phonetic`, on by default, with matches that do not
  clear its guards offered as suggestions rather than written.
- A menu-bar app with push-to-talk on right Command: capture, recognition, the text
  pipeline and insertion at the cursor. A person has dictated with it. The microphone is
  opened as the key goes down and a short sound says when to speak; nothing heard before
  that is kept. Text is
  written into a field that will take it and pasted everywhere else, including into
  applications that will not say where their cursor is; a password field is refused.
- The words can appear in the indicator while you are still speaking, about a quarter of
  a second behind with Qwen3-ASR. What is typed is still decided after you let go. It is
  a switch, and off until asked for.
- The mouse as well, when it is switched on: the left button held still for three
  seconds begins a recording the moment the ring fills, with the button still down, and
  it goes on with nothing held; two clicks of the middle button, or a click on the
  indicator, end it and type it. A press that moves before then never begins one. A move
  after it, with the button still down, is a drag in the application, which may select
  what the dictation then replaces, and the recording goes on. Beginning without the
  release has not been tried by hand yet.
- A settings window for the key, the microphone, the model, the mode and the profile, with
  the permissions and their state. The microphone can be fixed to one device.
- A history window: every sentence of the session, what the dictionary and the rules
  changed in each, and a way to say what a wrong word should have been, in force from the
  next sentence.
- When you switch it on, the sentences are kept on this Mac as text, and are there after
  a relaunch. `sayingtype words` counts them and lists words that may have been heard
  wrong, with where they were said, for you to add to the dictionary or not. Off until
  you ask.
- When a sentence has gone in, one word that says so and is gone inside a second. When it
  has not, that it failed, why, and that the history has it.
- Your own dictionary and rules are read again when you save them, and a file with a
  fault in it is left out and named and does not stop dictation.
- The built-in recogniser keeps a whole dictation. It answers in pieces, divided where
  you pause, and only the last piece used to be written.
- A switch that leaves the full stop off the end of each dictation, for whoever says one
  thought in several holds of the key. The settings call it 句尾加句號 and it is on until
  you switch it off; nothing is left off until you do.
- A settings window that is mostly settings. What each one does is said when you press
  the ⓘ beside it, and is closed again the next time the window opens. A permission
  that is missing or a microphone that is not connected is said without being asked.
- Holding the key and saying nothing is answered with 沒有聽到內容, where it was called
  a failed recognition.
- 1,012 tests in 97 suites pass. Acceptance cases 001 and 002 both pass.

Run end to end from audio of that same sentence, small model, writing profile, the pipeline
produced the expected text with one extra full-width comma, which the recogniser inserted
where the speaker paused. Deleting it would be deciding the user did not pause, which is not
the pipeline's call. Model load 22.5 s cold, recognition 1.07 s for 6.6 s of speech, 19
dictionary terms supplied to the decoder.

Not built yet:

- Polish mode. The mode exists and its place in the pipeline is reserved, but no model is
  called.

The product is called SayingType. You say it, it types it.
