# SayingType architecture

This document is for an engineer about to change this code. It assumes Swift and macOS, and
nothing about this project.

The product is a local-first dictation tool for Apple Silicon macOS. The user holds a key,
speaks, releases, and what they said appears at the cursor of the frontmost app in
Traditional Chinese. Nothing leaves the machine.

The principle that decides every design argument below is that the system writes what the
user said. It repairs recognition errors, restores proper nouns, and fixes punctuation and
formatting. It does not improve phrasing, add information, or restyle the user's voice.
Polish mode is the one place a model may touch wording, and Polish mode is not built.

Layer priority is fixed: Dictionary > Rule Engine > LLM. Deterministic layers outrank
probabilistic ones, because a deterministic decision can be explained, reverted precisely,
and unit-tested.

## Status

The SwiftPM package's targets are `SayingTypeCore`, `SayingTypeAudio`,
`SayingTypePlatform`, three engines (`WhisperKitEngine`, `Qwen3ASREngine`,
`AppleSpeechEngine`), `SayingTypeCommands`, `SayingTypeCLI`, `SayingTypeInterface`,
`SayingTypeApp`, `SayingTypePhone`, and a test target each for the core, the platform
layer, the interface, the Qwen3-ASR engine, the built-in engine and the phone's
decisions. The phone app itself is an Xcode project in `iOS/`, on the `ios` branch.

Built and covered by tests: `AnnotatedText`, the segment-based text representation, with
layer authority enforced at the point of edit; `ScriptNormalizer`, `DictionaryResolver`,
`RuleEngine` and `Pipeline`; the `TranscriptionEngine` protocol and `WhisperKitEngine`, with
vocabulary prompt biasing; `ContextEngine`; and the CLI commands `sayingtype correct` and
`sayingtype transcribe`. 105 tests in 12 suites pass, and acceptance cases 001 and 002 both run and pass.

Built, but outside the test suite because it needs AppKit: `SayingTypeApp`, a menu-bar
skeleton with a status item, mode and profile submenus, and a Correct Clipboard command that
runs the text pipeline over the pasteboard; and `Scripts/make-app.sh`, which assembles and
signs `SayingType.app` by hand.

Not built: the hotkey, audio capture, cursor insertion, the recording HUD and Polish mode.
Where those appear below they are marked as planned.

Numbers quoted here come from `docs/measurements.md`, which records what was produced by
running code on this machine.

## The pipeline

```
  [ audio file ]                              planned: microphone, VAD, push-to-talk
        |
        v
  ContextEngine.makeContext()          picks profile, language "zh", and the vocabulary
        |                              that fits the decoder prompt budget
        v
  TranscriptionEngine.transcribe(audio:context:)
        |                              WhisperKitEngine encodes the vocabulary into
        |                              DecodingOptions.promptTokens
        v
  Transcript.text                      a plain String, and the last point at which it is one
        |
        v
  AnnotatedText(raw:)
        |
        v
  1. ScriptNormalizer.normalize        layer .script       Simplified -> Traditional, ICU + phrases
        |
        v
  2. DictionaryResolver.resolve        layer .dictionary   longest exact alias match
        |
        v
  3. RuleEngine.apply                  layer .rule         YAML rules, span-aware conditions
        |
        v
  4. LLM polish                        layer .llm          NOT BUILT, Polish mode only
        |
        v
  AnnotatedText.rendered               stdout or pasteboard, cursor insertion planned
```

The order of stages 1 to 3 is fixed in `Pipeline.run`, and the reasons are specific.

**Script normalisation runs before the dictionary** because the dictionaries and the rule
files are written in Traditional Chinese only. Whisper mixes Simplified characters into
otherwise Traditional output: a measured run returned `也是过` for `也試過` and `奥德塞` for
`奧德賽`, and one model returned almost entirely Simplified text. If the dictionary ran
first it would have to carry a Simplified alias for every entry, and every rule condition
would have to test both scripts. Converting first means everything downstream can assume
Traditional and stop thinking about it.

**Conversion does not touch what is already Traditional.** ICU does the converting, and
left to itself it rewrote one in six of the everyday words Taiwan writes with a character
that is also a Simplified form: 干擾 to 乾擾, 挽回 to 輓回, 天后 to 天後. Its phrase rules
are keyed on Simplified neighbours, so a word already written correctly is the word they
cannot see. `ScriptNormalizer` therefore asks the text which script it is in, clause by
clause, converts only Simplified-only characters where the answer is Traditional, and
lets `ConversionGuards` stop the changes Taiwan does not write. A guard can only stop a
change (`docs/measurements.md` section 31).

**Where ICU has no rule, a table of phrases chooses.** A Simplified 复 is 復 or 複, and
ICU writes 重復 for 重复. `PhraseTable` reads OpenCC's phrase table, which ships as data
in the core's resources, and in a clause judged Simplified its spelling of a phrase is
laid over ICU's. None of OpenCC's code is used; the matching, longest phrase first from
the left, is thirty lines. The table is a second opinion and not an authority, because
it was measured to be wrong in three ways: it writes the spelling a dictionary gives
first (平臺, 傢俱), it finds its two-character protective entries across word boundaries
(影后 in 看完电影后), and it reads a sentence one way (他钟 before 钟爱). So a guard can
stop its changes as it stops ICU's, a phrase that changes nothing is believed only at
three characters or more, and where another phrase of the table over the same character
agrees with ICU, ICU's spelling stands. Traditional text is never looked up, so an
engine that writes Traditional is untouched by all of this. When the resource cannot be
found the conversion is ICU's alone and the app says so in its log; nothing stops
(section 33).

**The system's word division settles what the phrases leave open.** Both sources match
characters and know nothing of words, so ICU finds a watch in 歌手表演 and the table an
empress in 太后悔. `WordDivision` says where words end, by the Simplified lexicon and a
clause at a time, and is asked in four places: which of two phrases that disagree was
there, whether the system's phrase ran over the beginning of a word, whether a short
phrase that keeps a character is a word, and whether a 里 follows something that has an
inside. It is never an authority: believing only whole words spoiled more than it
mended. `TaiwanSpellings` holds what neither source offers, and is meant to stay small:
fifteen forms (啟 for ICU's 啓), the 裡 of 公司裡, and some fifty words. Every character
that comes out is the one given, one of the two sources', or one of those, and a test
holds it (section 67).

**The dictionary runs before the rules** for two independent reasons. It outranks them, so
running it first means its output is already in place when the rules try to edit, and the
authority check has something to protect. And the rules need its spans: the whole point of
the first acceptance case is a rule that fires only between two dictionary spans of the same
category. A rule engine that ran first would see an undifferentiated string.

Stage 4 has a place reserved in `Pipeline.run` and a comment saying what it must do when it
lands: its output is discarded unless every dictionary span survived it verbatim.

Modes select which stages run. `raw` is script normalisation only. `correct` adds the
dictionary and the rules, and is defined never to call a model. `polish` will add the LLM.
Profiles are the other axis: `rules/default.yaml` always applies, and one of `writing`,
`coding` or `chat` layers over it.

## Annotated text

This is the central design decision, so it is worth being precise about the alternative that
was rejected.

The obvious representation is a `String` plus a list of ranges carrying provenance. It does
not work here, because every layer edits. The dictionary replaces `奧德賽` with `《奧德賽》`,
and every range recorded after that position is now wrong by two characters. Rules then
insert and replace again. Keeping a side table of ranges correct across an unbounded number
of length-changing edits is bookkeeping that has to be right every time, and it goes wrong
the first time someone adds a rule nobody thought about.

So provenance is attached to the text it describes:

```swift
public struct Segment: Sendable, Codable, Hashable {
    public var text: String
    /// Nil means this text is untouched since recognition.
    public var edit: Edit?
    public var continuesPrevious: Bool
}

public struct AnnotatedText: Sendable, Codable, Hashable {
    public private(set) var segments: [Segment]
    public private(set) var suggestions: [Suggestion]
}
```

`rendered` is the segments joined, and is the only thing that reaches the cursor. `original`
is what recognition produced, reconstructed by undoing every edit, and is what the test suite
uses to check that the pipeline did not invent content.

A second benefit falls out of this. The question a span-aware rule asks, "is the run to my
left a book title?", becomes an array lookup. `neighbours(of:)` returns the segments on
either side of a character range, and that is what rule conditions match on.

### The continuation flag

`Segment.continuesPrevious` exists to stop one specific bug, and there is a test named after
it.

When an edit consumes part of an already edited run, the run splits, and both halves describe
text that came from a single original. If both carried `edit.original`, `original` would
count that origin twice. The test `splittingAnEditedRun` makes the failure concrete: replace
`奧德賽` with `《奧德賽》`, then edit one character inside the result, and a naive
implementation reconstructs `我昨天讀奧德賽奧德賽跟鼠疫`.

The rule is that the head of a split keeps the origin and the tail is marked
`continuesPrevious`, so `originalText` returns the empty string for it. The same flag also
drives `isChange`, which distinguishes a segment whose text really differs from the
recognised text from one that merely carries an annotation. That distinction matters because
the dictionary annotates terms the user already said in canonical form, and the interface
must not report those as changes.

There is one case where the origin is divided instead (2026-12-19). A run whose origin is
exactly as long as itself was changed character for character, which is what script
conversion does, and conversion marks a run wherever characters changed with no regard
for words. An engine that writes Simplified gives `读奥德赛`; conversion marks `读奥` and
`赛`; the dictionary then takes `奧德賽` out of the middle. With the origin left whole on
the surviving head, the record read `读奥 -> 讀` and `德赛 -> 《奧德賽》`: every character
counted once and neither line true. Such a run is cut where the edit cuts it, each part
keeps its own share, and no part is a continuation. The record reads `读 -> 讀` and
`奥德赛 -> 《奧德賽》`. An edit that changed the length keeps the rule above, because
nothing says which character became which. The history window lists changes from these
records, which is what made the fault matter; `docs/measurements.md` section 38.

**What is removed leaves a record** (2026-12-19). `replace` used to discard every run
with no text, so replacing something with nothing left no run to carry the edit, and
`original` no longer gave back what was recognised. A run with no text is kept when it
has an origin (`Segment.isRemoval`). It has no place in `rendered`, is nobody's
neighbour, and is not where an insertion lands. A later edit strictly across it takes
what it removed into its own origin; one that begins or ends at it leaves it alone. It
has no text to protect, so the authority rule does not apply to it. Removing what an
earlier edit inserted leaves nothing, because nothing heard was removed.
`docs/measurements.md` section 40.

### Insertion gravity

`replace` with an empty range inserts. That opens a hole in the authority guarantee that the
replacement path closes carefully, so the insertion path handles it explicitly:

```swift
// Insertion gravity. A point exactly on a segment boundary is BETWEEN the
// two runs and belongs to neither, so it is always allowed. A point strictly
// inside a run is inside it, and the same authority rule applies as for a
// replacement: a rule may not push a character into the middle of
// 《奧德賽》.
if local > 0, local < chars.count,
    let existing = segment.edit, existing.layer > edit.layer
{
    throw EditError.protectedSpan(...)
}
```

Without gravity, either every insertion next to a dictionary span would be refused, which
would stop a rule adding a comma after a title, or every insertion would be allowed, which
would let a rule put a comma inside `《奧德賽》`. Both cases have tests:
`insertionIntoProtectedSpanIsRefused` and `insertionAtSpanBoundaryIsAllowed`.

A refused edit also leaves the text untouched. `replace` builds a new segment array and only
assigns it at the end, so a throw part way through a multi-span replacement discards the
partial work.

## Layer authority

`Layer` is declared in pipeline order, and its `Comparable` conformance deliberately does not
follow that order:

```swift
public var authority: Int {
    switch self {
    case .asr: 0
    case .script: 1
    case .llm: 2
    case .rule: 3
    case .dictionary: 4
    }
}
```

Running later does not earn the right to overwrite. The LLM runs last and has the least
authority of the three editing layers, above only the raw material it works on.

The guarantee is enforced by `AnnotatedText.replace` throwing `EditError.protectedSpan`, not
by convention. This is the important part. A comment saying "rules must not touch dictionary
spans" is a rule an author can forget. An operation that fails cannot be forgotten. The rule
engine catches the throw and skips that candidate quietly, with a comment recording that the
condition system is advisory and this is the hard guarantee. The script normaliser catches it
too and yields, because script conversion is the lowest-authority text change there is.

## The dictionary layer

One YAML file per category, and the top-level key is the category name, which becomes the
span category rules match on.

```yaml
books:
  - canonical: "《奧德賽》"
    aliases: ["奧德賽", "奧德塞", "奧的賽"]   # 奧的賽 observed from a real run
    match: phonetic
    note: "Homer, The Odyssey"
```

Load order is `global.yaml`, then the topic files in name order, then everything under
`projects/`. Later entries win, and `merge` keys on the pair (canonical, category) so a
project file extends a global entry rather than shadowing it with a duplicate. Sorting is
explicit throughout the loader because YAML mappings are unordered and loading has to be
deterministic.

Matching is longest-first, left to right, non-overlapping. The index is keyed on the
lowercased form, so Latin aliases match regardless of case, and `maximumFormLength` bounds
the lookahead at each position.

An entry may say `extends: true` (2026-12-19). It then gives its aliases to the term of
that name, wherever that was declared, and is nothing else: the term keeps its category,
its conditions and its other aliases, and moves to the end, as anything said last does.
With no such term it is an ordinary entry. It exists for `TaughtTerms`, the words a person
teaches from the app's history window or with `sayingtype teach`, which are kept in one
file the app owns, `added-in-app.yaml` in the person's own dictionary folder, read after
every other. Declaring the term again there would have meant copying the shipped entry
to add one alias to it. `TaughtTerms.lesson` checks a lesson against the dictionary before
it is kept: the word meant takes the dictionary's spelling if it has one, and a word that
is how the dictionary writes a term cannot be taught as a mistake, since that would make
a second pass change what the first wrote. `ChangeSummary` is what the window reads: the
dictionary's and the rules' decisions listed, and conversion, punctuation and spacing
counted. Section 38.

### Why idempotence works

`resolve(resolve(x)) == resolve(x)` is a required property, and it is bought by one line:

```swift
/// Everything that should resolve to `canonical`, including `canonical` itself.
public var matchableForms: [String] {
    aliases.contains(canonical) ? aliases : [canonical] + aliases
}
```

`《奧德賽》` contains `奧德賽`. On a second pass, a resolver that indexed only the aliases
would find the alias nested inside its own canonical form and produce `《《奧德賽》》`. With
the canonical form in the index, longest-match consumes the five-character canonical form
first, records it as a no-op, and never examines the three-character alias inside it. The
test `nestedCanonicalIsNotRematched` runs the resolver five times over and asserts the result
is still `《奧德賽》`. This is not a hypothetical hazard: the biased decoder already emits
canonical brackets sometimes, so the resolver really does see its own output as input.

A term the user already said in canonical form is annotated rather than skipped. The text
does not change, but the span and its category appear. Without this, a rule that depends on a
neighbouring category would fire or not depending on whether the user happened to say
`奧德賽` or `《奧德賽》`, which is the kind of inconsistency that is very hard to diagnose
later. `Segment.isChange` is how the interface tells the two apart.

## Why phonetic matching is not on by default

Chinese ASR errors are homophones. It is natural to reach for a phonetic similarity metric
and a threshold. That was built as a prototype and measured, and the measurement is the
reason the architecture looks the way it does.

ICU gives toned pinyin for free through
`CFStringTransform(m, nil, kCFStringTransformMandarinLatin, false)`. The prototype added tone
extraction, a syllable split into initial and final, Taiwanese-Mandarin confusion sets (zh/z,
ch/c, sh/s, n/l, an/ang, en/eng, in/ing) and syllable-level alignment. Measured scores:

```
WANT MATCH                              WANT NO MATCH
0.967  奧德塞 ~ 奧德賽                   0.950  鼠疫 ~ 數億
0.875  卡謬   ~ 卡繆                     0.950  鼠疫 ~ 書意
0.783  歐拉馬 ~ 奧拉馬                   0.967  異鄉人 ~ 一箱人
0.963  卡爾維諾 ~ 卡爾維洛               0.675  鼠疫 ~ 樹葉
0.986  杜斯妥也夫斯基 ~ 杜思妥耶夫斯基   0.550  康德 ~ 看到

worst wanted match 0.783 < best unwanted match 0.967
```

The classes are not linearly separable. No threshold works, and tuning the weights does not
help: `鼠疫` and `數億` differ by the tone of one syllable, which is exactly the size of
difference that `奧德塞` and `奧德賽` also have, and that one must be accepted. This is a
property of Mandarin, not a defect of the metric. Short terms are dense in homophone space.

Two design consequences follow, and both are already in the code.

**Match aggressiveness belongs to the entry, not to a global threshold.** `MatchPolicy` is a
per-entry field with values `exact` and `phonetic`. `鼠疫` is declared `match: exact` in
`books.yaml` with a comment saying why. `杜斯妥也夫斯基` is distinctive enough that sound is
safe evidence. One global setting cannot express that, because the right answer differs per
term.

**Anything short of an exact hit is a suggestion, not a silent substitution.** `Certainty`
has three cases and `isSilentlyApplicable` is false for `.suggested`. `AnnotatedText.suggest`
records a proposal without touching the text. Silently turning `數億` into `鼠疫` would be
rewriting the user, which is the one thing the product may not do.

The phonetic layer is built. `Pinyin` turns text into syllables using ICU's transliteration,
which costs no bundled data, and `PhoneticMatcher` scores two strings by aligning those
syllables with Taiwanese-Mandarin confusion sets. `DictionaryResolver` runs it after the
exact pass, over the runs of text the exact pass did not claim.

The guards are the design. A silent substitution needs the entry to declare
`match: phonetic`, at least three syllables, a score of 0.86 or better, a margin of 0.08
over the next best candidate, and the text not to be a single word to the system's Chinese
segmenter. Anything that clears 0.78 but fails a guard becomes a suggestion carrying the
reason. So `澳德賽` becomes `《奧德賽》`, `奧德瑟` is only suggested, and `數億` is left
exactly as the user said it.

One constraint is worth stating because it was learned from a bug rather than designed in: a
candidate window may only cover characters that carry a pronunciation. Punctuation has no
syllables, so `奧得賽。` scored identically to `奧得賽`, the window took both, and the
sentence lost its full stop. A test now asserts that no punctuation in the input is ever
missing from the output.

Acceptance case 002 passes, though not by this path. Its input is the literal output of
`openai_whisper-base` on synthesised audio of case 001, and the errors in it, `奧的賽`,
`數義` and `卡妙`, are all recorded as exact aliases marked `# observed`. An error we have
actually seen gets written down; pronunciation matching is for the ones nobody has written
down yet.

Note also what case 002 does not expect: the ASR heard `獨` for `讀`, and the expected output
leaves `獨` alone. No dictionary entry covers an ordinary verb, and inventing a correction
there would be rewriting. That is Polish mode's problem, not Correct mode's.

Vocabulary biasing has made this less urgent than it looked. With dictionary terms in the
decoder prompt, every proper noun in the acceptance sentence came back intact, leaving
nothing for phonetic matching to repair.

### Proposing entries from what was said

Similarity by sound cannot decide, so it is used where a person decides. Once keeping is
switched on (`HistoryKeeper`, which is the one place that asks the setting before
anything is written), `HistoryStore` keeps each sentence as a line of JSON, with its
annotated result, readable by its owner alone and capped at 20,000 sentences or 50 MB.
`UsageReport` reads those lines, text in and a report out: the words used most by the
system's segmenter, runs of whole words that recur and that it does not know, words whose
syllables are the same, and runs that sound like a dictionary term or a frequent word and
are written otherwise. Candidates are found by a coarse class per syllable, its onset and
rhyme each standing for every one it can be confused with (`SoundClass`), and judged by
`PhoneticMatcher` as anywhere else. `sayingtype words` prints it, with pieces of the
sentences each candidate came from, and writes nothing: what goes into the dictionary is
what the person says yes to. `docs/measurements.md` section 50.

## The rule engine

Rules are data in `rules/*.yaml` so that a rule can be read, disabled and tested without a
rebuild. The schema:

```yaml
rules:
  - id: punctuation.comma            # stable, recorded on every edit it makes
    description: "..."               # for humans and for the "what changed" view
    match: { literal: "," }          # or { regex: "..." }
    replace: "，"                    # $1 templates available with regex
    # translate: { "一": "1" }       # in place of replace: each character by its entry
    when:
      left: { script: han }
      right: { script: han }
      unlessWholeText: "..."         # a regex; where all of the text matches, apply nowhere
    enabled: true                    # defaults to true; false waits to be asked for
disable:                             # ids from earlier files to switch off
  - punctuation.period
enable:                              # ids from earlier files to switch on
  - fillers.hesitation-clause
```

**Three shipped rules take something out, and wait to be asked for.** Every rule corrects
the form of what was said except those called `fillers.`: `hesitation-inside` and
`repeated-word`, which section 70 of the measurements describes, and the first of them,
`fillers.hesitation-clause`, which drops a clause that is nothing but 嗯 or
哦: a sound made while thinking, which Qwen3-ASR writes down. It removes something that
was said, so it ships with `enabled: false`. A setting in the app, `--enable-rule` on the
command line and `enable:` in a rule file of one's own switch it on by its identifier
(`RuleSet.switchingOn`, `Pipeline.load(enabledRules:)`). The first two are applied before
a person's own files are read, so a file that lists the rule under `disable:` has the
last word, and within one file off wins over on. `unlessWholeText` is there for it: an
utterance that is only that sound is an answer, and dropping it would type nothing.

Two more wait in the same way and for another reason, that each is a preference:
`punctuation.final-full-stop` leaves the full stop off the end of a dictation, and
`numbers.spoken-digits` writes four or more digits said one by one as figures.

**`translate` is for what one replacement cannot say.** A code read out digit by digit
is ten characters, each with a figure of its own; a pattern finds the run and no
template can write it. A rule with a `translate` has no `replace`: each character of the
match that has an entry is written as that entry, and the rest stay
(`RuleEngine.translated`). It is the one thing `numbers.spoken-digits` needed that the
schema did not have. What decides whether a run is digits said one by one is all in
that rule's pattern: the whole stretch of numerals is matched or none of it, so a
stretch with 十百千萬億兆 or 兩 in it or beside it is never divided, and a run across
點 from a number, or touching a figure already written, is left. A figure one space off
counts as touching, because the spacing rules that run afterwards put that space there,
and what a first pass left a second must leave. `docs/measurements.md` section 53.

**An edit is the characters that change, not the characters that matched.** A rule that
corrects a word only in some company has to match the company: `(明天)在(見)` to
`$1再$2`. Replacing the whole match would record 明天 and 見 as the rule's work, and
would be refused when either was a dictionary term, so the correction would silently not
happen in the sentences where the dictionary had been at work. `RuleEngine.change` takes
away what the match and its replacement share at the start and at the end. Conditions are
still judged on the whole match.

**A rule file is checked when it is loaded.** A pattern that does not compile would throw
on every sentence. A `$3` the pattern has no group for is replaced with nothing, and `\1`
is read as the digit 1; neither is an error to the system's regular expressions, and each
quietly damages text. `RuleLoader.fault` refuses all three and names the rule. Of a
`translate` it refuses an empty table, a key that is not one character, which would
never be met and would do nothing, and a rule that has a `replace` as well.

A profile layers over `default.yaml`. A redefined rule replaces the earlier one in place
rather than being appended, so adjusting a default rule does not move where it runs in the
sequence. `coding.yaml` is nothing but a `disable:` list, because full-width punctuation is a
syntax error in every language the user is likely to be dictating into.

A person's own rules are a third layer, after the profile: every file in
`UserLocations.rulesDirectory`, in name order, whatever the profile. They come last
because they are written against text as the shipped rules leave it, and so that they can
switch a shipped rule off. Unlike a shipped file, one of these that cannot be used does
not stop anything. It is left out, and `Pipeline.problems` says which and why, because a
slip in a file edited by hand must not cost the person the sentence they have just said.

The same holds for their own dictionary folder since 2026-12-19
(`DictionaryLoader.loadPersonal`), and a problem names its folder. Two things make a
dictionary file one that cannot be used which did not before: a key that is not an
entry's, and a `match` that is neither `exact` nor `phonetic`. The synthesised decoder
passed over an unknown key without a word, so `not_preceded_by` left an entry with no
condition and it applied everywhere; entries are decoded by hand and every key is looked
at. The whole file is left out, not the one entry, so that nothing is used with half of
what it says.

**The pipeline is built again when a person's files change.** `PersonalFilesStamp` is
which files the two loaders would read, asked of the loaders, with each one's size and
date. Whoever keeps a pipeline between sentences takes one before each sentence and
compares; the app does. It costs a listing of two folders and reads nothing.
`docs/measurements.md` section 42.

Conditions can test the character class of the neighbouring character, the category of the
neighbouring dictionary span, or a literal prefix or suffix. `ScriptClass.of` has one
non-obvious ordering, which is documented in the code and has its own test:

```swift
if character.isWhitespace { return .space }
// Han before digit, deliberately. 一二三四五六七八九十百千萬 are Han characters that
// Swift also reports as numbers, so testing `isNumber` first silently classifies
// most Chinese numerals as digits and every rule conditioned on Han stops firing
// next to them.
```

Han detection uses `scalar.properties.isIdeographic` rather than a hand-written code point
range. The obvious `U+4E00...U+9FFF` misses `〇`, all of Extension A, and the whole
supplementary plane, and the symptom would be rules quietly not firing.

### The conjunction rule, and why rules read spans

The first acceptance case is built around a trap. The user says:

```
我昨天讀奧德賽跟鼠疫，我覺得卡繆對荒謬的處理跟異鄉人有點不同。
```

and the expected output turns the first `跟` into `和` while leaving the second one alone.
A global replacement of `跟` with `和` looks like tidying and is actually an opinion about the
user's sentence: the second `跟` joins a verb phrase to a title, not two items in a list.

The distinguishing feature is structural. The first `跟` sits between two dictionary spans
that are both book titles, and the second does not. This single condition is the reason the
pipeline carries annotated text at all.

The rule was first written as "same category" rather than "category books", so that it would
not have to be rewritten for every category that gained entries, with a test proving it
generalised to `ai` entries. That was the wrong generalisation, and it took a real dictionary
to show it. With fifty shipped entries the rule almost never fired outside the acceptance
case. Once a person's own dictionary supplied several hundred terms, any two places, people
or tools joined by `跟` had it rewritten, in sentences where nothing was being listed and
where the two words are interchangeable in speech. The user's decision (2026-12-16) was that
only book titles get this treatment, so the shipped rule names `books` on both sides.
`betweenSameCategorySpans` stays in the schema, tested, and no shipped rule uses it.

### Idempotence

Rules run once each, in file order. There is no fixed-point loop. That makes the result
deterministic and guarantees termination, and it leaves idempotence as a property of the
rules themselves rather than something the engine papers over by iterating.
`verifyIdempotent` applies the set twice and compares, and the suite asserts it for every
shipped profile and every acceptance fixture. A rule set that keeps firing turns a dictation
tool into a loop, and the mistake is easy to make: a rule that rewrites `,` to `，` between
Han characters is fine, and one that also matches its own output is not.

## The ASR seam

`TranscriptionEngine` is deliberately narrow: an identifier, a state, `prepare(progress:)`,
and two `transcribe` methods taking audio and a `RecognitionContext`. Nothing else. The
narrowness is the point, because the protocol has to fit whisper.cpp and a cloud engine
later without anything upstream noticing. Anything that leaked into the protocol would be
something the next engine has to fake. Qwen3-ASR was the first test of that: a different
kind of model on a different framework, and the protocol did not change.

`prepare` is separate from initialisation because loading is slow enough to need a progress
indicator. A large model took 139 seconds on first load on this machine, most of it Core ML
specialising for the Neural Engine, and silence during that wait reads as a hang.

`WhisperKitEngine` is an actor because `WhisperKit` is an `open class` with no `Sendable`
conformance, and its `transcribe` methods are non-isolated and `async`. Calling one from
inside an actor hands the instance to the cooperative pool, which Swift 6 rejects. The
instance is therefore held in an `UncheckedBox`, and the unchecked conformance is sound for a
stated reason rather than as a convenience: the only reference lives in the actor, it is
handed out solely inside that actor's own methods, and the actor serialises them. Storing a
`WhisperKit` anywhere else breaks that argument.

The engine's default model is `openai_whisper-large-v3-v20240930`, OpenAI's large-v3-turbo,
unquantised, 1.5 GB. It replaced `openai_whisper-small` once there was a real voice to
measure on: 15.8% of characters wrong against 27.1%, at 0.83 s a sentence against 0.58 s.
`small` had been chosen on synthesised speech, where it did better than the quantised turbo.
That comparison was not wrong, but it was the wrong one: it measured a different build of the
model on a voice nobody has. Choose models with `sayingtype bench`, on recordings of the
person who will use it. `docs/measurements.md` section 24 has the figures.

Three things about how the engine is run come from the same measurements:

- **Silence must come back as nothing.** WhisperKit's first-token threshold is the only thing
  that achieves it; its no-speech probability read zero for everything. But the threshold
  also swallows real sentences whose first word is uncertain, which a prompt makes likelier.
  So the gate is set per model from measurement, and a recording that comes back empty with
  a prompt is decoded once more without one.
- **The encoder runs on the GPU**, the decoder on the Neural Engine. Faster than the other
  three arrangements on the one machine measured.
- **Models live in SayingType's own folder** and are loaded from disk without asking the
  network first. `ModelStore` in the core does the looking, so it is tested.

Language is `"zh"`. `"zh-TW"` yields empty output; it is not a valid Whisper language code.
Traditional output is achieved by the script normaliser, not by this field.

### Vocabulary prompt biasing

`DecodingOptions.promptTokens` takes token identifiers, not text. That is why encoding has to
happen inside the engine, where the tokenizer is:

```swift
let prompt = ContextEngine.promptText(for: context)
let tokens = tokenizer
    .encode(text: " " + prompt)
    .filter { $0 < tokenizer.specialTokens.specialTokenBegin }
guard !tokens.isEmpty else { return options }
options.promptTokens = tokens
options.usePrefillPrompt = true
```

Special tokens are filtered out because letting one into the prompt derails decoding. Terms
are joined with the Chinese enumeration comma `、`, which is how such a list would actually be
written, so it sits naturally in the model's prior rather than looking like markup.

**How much vocabulary to send is the engine's decision**, stated as
`TranscriptionEngine.vocabularyTokenBudget`, because the price differs between engines by an
order of magnitude. A Whisper decoder reads its prompt a token at a time on every sentence:
five terms cost a quarter of a second on large-v3-turbo and thirty cost three quarters.
On a real voice with a personal dictionary of several hundred terms, of which the prompt can
hold the thirty misheard most often, that bought no measurable accuracy, so WhisperKit asks
for none. What it always sends is one sentence written the way the output should look,
`ContextEngine.styleExample(for:)`, which is what makes the model punctuate. An engine that
takes a list of strings to listen for, as the system recogniser does, keeps the full budget.

When the dictionary is small enough to send whole, the terms do work, and this is the
evidence. On the technical-vocabulary fixture, `openai_whisper-small` without the prompt
returned `我在用Alema跑本地模型,也是過Whisper, Fit跟Comfy UI。` and with it returned
`我在用Ollama跑本地模型,也是過WhisperKit跟ComfyUI。` With biasing on, everything left for the
pipeline to fix is formatting, which is exactly the division of labour the architecture
assumes.

**The prompt carries spoken forms, not canonical forms.** This was learned from a bug. An
earlier run produced `跟「《異鄉人》」有點不同`. The Context Engine had been sending canonical
forms into the prompt, brackets and all. The model learned to emit brackets, chose the wrong
pair, returned `「異鄉人」`, and the dictionary then wrapped its contents again.

The fix was not to teach the resolver about mismatched brackets. It was to stop sending
written forms to a component whose job is to hear words:

```swift
/// How the term is said out loud, which is what the decoder prompt should contain.
public var spokenForm: String {
    let stripped = String(canonical.filter { !Self.enclosingMarks.contains($0) })
    if !stripped.isEmpty { return stripped }
    return aliases.first ?? canonical
}
```

The general lesson is worth keeping. When a bug appears at a boundary, check whether
something crossed it that should not have.

### The second engine to be built, and the default: Qwen3-ASR on MLX

It became the default on 2026-12-19, by the decision of the person using it: as accurate
as Whisper on their voice, a quarter of the wait, and the same text with a pause in the
sentence as without one. The default is stated in two places that do not share a module,
`DictationController.defaultModel` for the app and the `--model` option of each command;
both read `Qwen3ASREngine.engineName`.

`Qwen3ASREngine` is not a wrapper. mlx-swift supplies arrays and their operations on the
GPU, and everything that makes those into a recogniser is in the target: a byte-level BPE
tokenizer, Whisper-style log-mel features, the audio encoder, the Qwen3 language model that
writes the transcript, and a download checked by SHA-256. That was a choice. The packages
that already do this in Swift bring a tokenizer library, a Hub client and their own
dependencies with them, and this project had just removed a pin that pulled in nine
packages. One dependency was approved, so one was added. It cost about 1,700 lines, and it
means a change in the model's format is this project's to follow.

What the model is: sixteen-kilohertz audio becomes 128 mel bands a hundred times a second;
three strided convolutions and 24 transformer layers turn each second into thirteen vectors;
those are placed in a chat prompt where placeholder tokens stand, and a 28-layer language
model continues the prompt with the text. The encoder attends within windows of eight
seconds, so it has no length limit. The language model does, in practice.

Five decisions are worth knowing before changing it, each from `docs/measurements.md`
section 25:

- **Correctness is agreement with the reference**, at every stage: same tokens from the
  tokenizer, features within 2e-4, encoder output within 2e-6, and the same text token for
  token. `InstalledModelTests` repeats the end of that on any machine that has the model.
  When the output changes, compare stage by stage; do not judge by reading transcripts.
- **Silence is the model's own verdict.** The prompt is stopped one word early so the model
  can name the language, and it names None when nobody spoke. Forcing the language, which
  is what the model's documentation shows, produced `嗯。` over silence and, with vocabulary
  in the prompt, the entire vocabulary. `ContextEngine.isRecital` discards a transcript that
  opens with the terms it was given, as a second line.
- **No vocabulary by default**, although it is nearly free here, because it measured as no
  help and it narrows the silence gap on short phrases.
- **Text that spells a marker is text.** `<|im_end|>` typed into a dictionary entry is
  encoded as characters and cannot end the prompt. The reference tokenizer differs here, on
  purpose.
- **A long recording is cut into stretches of a minute at most**, at the quietest moment
  near each limit (`AudioSplitting`, in the core, tested without audio hardware). Longer
  stretches let the language model run on after the audio ends.

Two things about MLX itself. Its GPU kernels are Metal shaders, compiled by a component
Xcode does not install by default, and the compiled library has to travel with the binary:
`Scripts/make-app.sh` copies `mlx-swift_Cmlx.bundle` into the app's Resources and refuses to
finish without it. And MLX keeps every buffer it frees for reuse, without limit, which on a
long file reached 33 GB; the engine caps that at 128 MB at no cost in speed. Build for
release. Unoptimised, MLX's C++ is three times slower.

The engine is an actor, like the other. The model class is not `Sendable` and never leaves
it.

### The words while they are said

`LivePreview`, in the core, shows the text so far in the indicator while the key is still
down. No engine here takes sound as it arrives, and none was changed to. The preview asks
the engine for the text of everything recorded up to now, several times a second, through
the same `transcribe(audio:context:)` as everything else.

Three decisions shape it, and the first is the one not to undo:

- **It is a preview.** Releasing the key still does exactly what it did before: one
  recognition of the whole recording, then the pipeline, then insertion. The preview's
  text is never typed. So the feature has no way to make dictation less accurate, and
  that is the property to keep when making it quicker. Reusing a preview as the result
  would save a third of a second and would make what is typed depend on when the engine
  happened to be asked.
- **An engine has to offer.** `previewsWhileSpeaking` is a promise of two things: that an
  attempt takes a fraction of the time the sound took to say, and that the engine stops
  when its task is cancelled. The second matters more. At release, the attempt in hand is
  cancelled and the real one queues behind it on the same actor; an engine that finished
  its attempt regardless would add that to the wait. Measured, the wait is shorter with
  the preview than without.
- **Long recordings are settled as they go.** Every attempt starts from the beginning, so
  it takes longer the longer the person has spoken. Past `Pace.longestTail` the beginning
  is decoded once more, up to the quietest moment that still leaves a few seconds open,
  and its text kept; only what follows is decoded again.

What is shown goes through the same `Pipeline` as the final text. `LivePreview.ending`
cuts it to the room the panel has, keeping the end, since the last words are the ones being
checked. Both are pure functions with tests.

`sayingtype live` is the instrument. It plays a file to the engine at the speed it was
spoken and prints each change to the preview with how far behind it was, then does what
releasing the key does and times that. Figures are in `docs/measurements.md` section 26.

## The Context Engine and the prompt budget

`ContextEngine` decides which dictionary terms are worth decoder prompt tokens:

```swift
public static let tokensPerTerm = 6   // measured: 37 tokens for seven mixed CJK/Latin terms
public static let tokenBudget = 180   // conservative share of Whisper's prompt window
public var termLimit: Int { Self.tokenBudget / Self.tokensPerTerm }
```

Thirty terms. A dictionary of any useful size does not fit, and that constraint is what turns
per-app and per-project vocabulary from a nicety into a real feature. Something has to decide
what matters right now, and "right now" is exactly what the frontmost app and the active
project tell you. With an unbounded budget there would be no selection problem and no reason
to know the context at all.

The first version takes the highest-precedence entries by reversing the merged entry list, so
`projects/` wins over the topic files and those win over `global.yaml`, which is the load
order working as intended. `RecognitionContext.appBundleID` is the seam where the frontmost
application will select dictionaries later. The end-to-end run biased 19 terms and recovered
every proper noun.

## Module boundaries

```
SayingTypeCore       Foundation + Yams. No AppKit, no AVFoundation, no WhisperKit.
WhisperKitEngine    SayingTypeCore + WhisperKit. The only target importing WhisperKit.
Qwen3ASREngine      SayingTypeCore + MLX. The only target importing MLX.
AppleSpeechEngine   SayingTypeCore + Speech. The system's recogniser, on-device only.
SayingTypeCommands  SayingTypeCore + SayingTypePlatform + the engines + ArgumentParser.
                    Every command, as a library.
SayingTypeCLI        SayingTypeCommands. The `sayingtype` entry point and nothing else.
SayingTypeAudio      AVFoundation. Resampling to the 16 kHz mono an engine takes. Apart
                    from the platform layer so that a phone, which has no AppKit, has it.
SayingTypePlatform   SayingTypeCore + SayingTypeAudio + AppKit, AVFoundation, Core Audio.
                    Recording, keys, insertion.
SayingTypePhone      Foundation. What a tap on the phone means, which opening of the
                    microphone is live, what becomes of a sentence when the app leaves
                    the screen, the sentence left for the keyboard. The one target a
                    keyboard extension links.
SayingTypeInterface  SayingTypeCore + SayingTypePlatform + SwiftUI. What is on screen.
SayingTypeApp        All of the above. The menu, and the controller that joins them.
                    Started with `--command` it is no app: it runs one of the three
                    commands that read a recording, as itself, and ends.
SayingTypeCoreTests  SayingTypeCore only.
```

The hard rule is that everything between ASR output and cursor insertion lives in
`SayingTypeCore` and runs with no audio, no GUI, no permissions and no network. The whole text
pipeline is therefore testable in about 0.02 seconds, which is what makes a fixture-driven
suite worth having. If something needs to break this to work, that is a design signal worth
raising rather than routing around.

`dictionary/` and `rules/` stay at the repository root rather than inside a target. They are
user-editable configuration, and SwiftPM resources have to live inside a target directory.
Tests locate them from `#filePath`; the CLI walks up from the working directory; the app
prefers the copies `Scripts/make-app.sh` puts in its bundle and falls back to the repository
when it is run straight out of `.build`.

Acceptance cases are data in `Tests/Fixtures/acceptance/*.yaml`, not inline strings, so a
case can be read, added or disabled without touching Swift. A case declaring an unmet
`requires:` is skipped and printed, never deleted and never marked expected-to-fail. All
five package dependencies are MIT or Apache-2.0: argmax-oss-swift, which vends WhisperKit, is MIT
with Apache-2.0 portions, Yams and mlx-swift are MIT, swift-argument-parser is Apache-2.0
with the Runtime Library Exception, and swift-numerics, which mlx-swift brings, is
Apache-2.0 with the same exception. A sixth thing is bundled that is data and not a
package: OpenCC's phrase table, Apache-2.0, unmodified, with its licence beside it.
`THIRD-PARTY-NOTICES.md` records them all.

## The phone: an app, and a keyboard inside it

Begun on 2026-12-25, on the `ios` branch, in `iOS/`. The first build ran on the user's
phone that day; the keyboard's shape was tried three ways outside the repository and
built on 2026-12-26, and that last was tried there the same night: by the user's
account the orange dot came on and the sentence was typed, with some words misheard;
with the window pushed off the edge of the screen the key still worked and the dot
went out after the stop; and when they left the field without pressing stop the dot
went out, nothing was typed, and the sentence was in the app's list. **No more than
that is known of it on a phone.**
`docs/measurements.md` sections 51, 52, 54 and 56 have what was checked and what was not.

On a Mac one program hears, corrects and writes at another program's cursor. iOS lets
only a keyboard write there, and gives a keyboard little memory and, by Apple's
documentation, no microphone. So the work is divided in two, and the division is the
user's: **the app is the place of control, and the keyboard is what types.**

```
the keyboard   the key ── a request, and a "look" ──┐          ┌─ types it, once, at the
                                                    ▼          │  cursor of the app in front
               the folder both can read:  request · state · one sentence
                                                    │          ▲
the app        standing by → microphone → AppleSpeechEngine → Pipeline (SayingTypeCore)
               behind a small window                           └→ its own screen, always
```

What carries over from the Mac unchanged is everything the hard rule keeps in
`SayingTypeCore`: script conversion, the dictionary, the rules, the phrase table, and the
engine protocol. `AppleSpeechEngine` compiled for a phone as it was. The shipped
`dictionary/` and `rules/` go into the app as folders, as `Scripts/make-app.sh` puts them
in the Mac's bundle.

What does not carry over is the platform layer, all of it: keys, Core Audio devices,
Accessibility, panels. The phone has a recorder of its own over `AVAudioEngine`, and its
decisions are values in `SayingTypePhone`, tested on a Mac.

- **A tap begins and a tap ends** (`PhoneDictation`). A thumb held on glass for a
  paragraph is worse than a key held, and the Mac's own hands-free recording had already
  shown that a recording which goes on with nothing held is wanted. Nothing but the
  person throws away what was said: the limit, a telephone call and the app leaving the
  screen all end a recording and recognise what was heard.
- **Every opening of the microphone has a number** (`MicrophoneOpenings`), because the
  system's question, the first time, is answered whenever the person likes.
- **A failure that follows an absence is not believed the first time** (`Absence`). A
  phone stops an app that is not on its screen, and the engine with it; the sound is
  still in memory and is given to the engine again. An app ended while away loses the
  sentence, because the sound is nowhere else.
- **The keyboard holds nothing of the pipeline.** No dictionary, no rules, no engine. It
  links `SayingTypePhone` and the system's frameworks, and is a megabyte.
- **The keyboard reads nothing of what is typed around it** and has no network code,
  with Full Access or without. Full Access is asked for because without it a keyboard
  shares no folder with its app.
- **One sentence crosses, when asked, once** (`HandoffStore`). Writing dictated text to
  disk is something a person asks for, on the Mac by a setting and here by the press of
  the keyboard's key that the sentence answers. The file is its owner's alone, is
  removed by the keyboard as it takes it, by the app seven seconds after it was left if
  it was not taken, and unread after thirty seconds by whichever program looks. A
  sentence that cannot be removed is not typed, or it would be typed at every look.
- **What is copied is the system's to carry.** 複製 is the ordinary pasteboard, which
  Universal Clipboard takes to a person's other devices. That is the one way a sentence
  may leave the phone, by their own act, and whether it should is not decided.

### The keyboard's key, and the app standing by

A keyboard may not listen: the phone refused it fourteen times of fourteen (section
52). A trip to the app for every sentence was tried and the user did not want it. What
is built is the third shape, at their word on 2026-12-26: **the app stays alive behind
a picture-in-picture window, and the keyboard's key asks it for a sentence.**

- **The window is what keeps the app running, and it is put up by a person's tap, or
  for a trip** (`Standby`). It is a layer the app draws its own frames into: its name
  and one word, 待命中, 聆聽中 or 辨識中. Nothing here asks for one otherwise. It ends
  at the switch, at the person's hand, when the system takes it, and by itself after
  ten minutes with no sentence (`StandingBy`), which were five until the user said ten
  on 2026-12-28.
- **The audio session is one kind for the life of the app**: play-and-record, made
  active for a recording and inactive after it (`PhoneRecorder.settleSession`). A
  record-only session took the window down 0.7 to 0.8 s after it went active, four of
  four times; with one kind the window stood through the two recordings tried.
- **A press is a request in a file, and a notification that says only "look"**
  (`KeySignal`). Any program on the phone can post the notification, so it carries
  nothing and proves nothing: what is acted on is the request, taken once and removed
  first. The app writes what it is doing to a second file, with the press it is doing
  it for.
- **A start has conditions and a stop has none** (`KeyAnswer`). A start is acted on
  only if it is at most two seconds old, the app is idle, the window is up and the
  recogniser is ready. A stop or a cancel is obeyed whenever a recording is in hand,
  whatever its age and whatever has become of the window. **Do not make a stop depend
  on anything the system can take away**: the trial that did left the microphone open
  for two minutes.
- **A recording the key began is held by the keyboard saying it is there**
  (`KeyWatch`). Twice a second the keyboard writes that it is on the screen; when it
  has not for three seconds the app ends the recording and keeps the sentence. The
  clock that asks belongs to that recording alone, so that nothing else ending can
  stop it.
- **The key's decisions are a value** (`KeyDictation`), tested on a Mac: what a press
  means in each state, which of the app's words it believes (only those about its own
  press), when it types (only the sentence that answers its press, in time, on the
  screen), and what it sends when it leaves the field (a cancel).
- **A sentence has one writer, and which is a value too** (`ModelUse`). A person may
  choose a model that needs a gigabyte and the graphics processor, which a phone gives
  only sometimes; the built-in recogniser writes whatever the model does not, from the
  same sound. Taking whichever answers first was the other way and was not built: two
  answers to one press is a sentence typed twice. `ModelRunner` carries it out with the
  tasks and timers a value cannot have, through one chain, against a scripted model and
  a scripted clock.
- **A model that came by cable was checked by nobody, so the app is the judge of it**
  (`ModelFiles`). Its files are held to the sizes and fingerprints they were published
  with before it can be chosen, and what was found is written down, not a verdict, so
  that a table that changes is believed at once. A load that ends the app leaves a file
  behind (`LoadMark`) and is not begun again by itself.
- **With the app not standing by, a press is a trip** (`Trip`, at the user's word on
  2026-12-28): the keyboard leaves a request and opens the app, which listens at once,
  puts its window up and goes back by itself to the app the person was in. Going back
  is not something Apple offers, so it rests on two things Apple has not published,
  and on nothing else of that kind: which app the keyboard is in, and opening that app
  again (`HostApp`, the one file in the app that uses them; in the keyboard, one
  number read). **Every step has one answer when something is missing, refused or
  slow: the app stays in front, still recording, and says how to go back by hand.**
  The microphone is asked for first and the app leaves only when it listens and the
  window is up; the name of the other app is believed only when the system's record
  and the keyboard give the same process number (`HostPairing`), and is held in one
  field of memory until the return is decided. Nothing unpublished is looked up until
  a trip first needs it, so the worst a release of iOS can do is end a trip. **Nothing
  runs as the keyboard's program loads and no method is replaced**, which other
  projects do to learn more; the price is that a trip from a place that closes when it
  is left, a share sheet or Spotlight, cannot be refused. Not yet on a phone;
  `docs/measurements.md` section 71.
- **The app has an address, and the address means nothing.** It is how a keyboard
  brings its app forward, and any program can open it; what is acted on is the request
  in the folder, removed first and held to its age, three seconds for a trip. The
  keyboard has no network code, nothing of the pipeline, and no claim on the
  microphone.

What none of this has is a test of the lines that join it to the microphone, the
window and the text field: `DictationModel`, `Standby`, `KeyboardModel`.

The Xcode project is the one exception to "do not add a `.xcodeproj`". It has two targets
and no code: its sources are two folders it reads from disk, and everything else is the
package one folder up. The team that signs a build is in a file git ignores.

## The macOS app layer: a skeleton, and a constraint set

What exists is `SayingTypeApp`, an AppKit menu-bar shell, and `Scripts/make-app.sh`, which
assembles and signs the bundle. None of the dictation path is built: no hotkey, no audio
capture, no insertion, no HUD. What follows is the constraint set already established, so
that whoever builds the rest does not rediscover it.

- **Non-sandboxed.** Controlling other apps through the Accessibility API and posting
  synthesized input do not work under App Sandbox. Distribution is direct download or a
  Homebrew cask, notarized, not the Mac App Store.
- **Push-to-talk needs key-down and key-up.** That constrains the mechanism. Carbon's
  `RegisterEventHotKey` delivers both edges for modifier-plus-key combinations and needs no
  permission. A modifier held on its own cannot be registered that way and needs an event
  tap plus Accessibility. Right Command, the default trigger, is watched by a listen-only
  tap in `ModifierHoldMonitor`; what counts as a hold rather than a shortcut is decided by
  `ModifierHoldPolicy`, a value type tested without a keyboard. A tap receives no keyboard
  events while Secure Input is on, so the Carbon chords stay available.
- **The mouse can begin a recording, when asked to.** `MouseHoldMonitor` is a second
  listen-only tap, there only while the setting is on; `MouseHoldPolicy` decides, as a
  value, that a left button held still has become a hold and that two middle clicks end
  the recording. The hold begins the recording at its threshold, with the button still
  down (2026-12-22); the release and any drag after that are the application's and
  nothing to the recording. The left button is never withheld, so such a drag may select
  what the dictation then replaces, which the user accepted over a tap that holds it. For
  the length of a recording begun that way `MiddleButtonGate` is the one active tap: it
  withholds the middle button and nothing else, on a thread of its own, and fails open
  when the main thread stops answering or its time is up.
- **Insertion is a fallback chain.** Accessibility API on the focused element first,
  pasteboard plus Command-V second, with the previous pasteboard contents restored.
  Synthesized keystrokes cannot type CJK reliably, so keystroke synthesis is not an option.
  The first target app is Cursor, so the chain has to work in Electron.
- **The paste does not wait to be told where the cursor is.** An Electron application
  builds no accessibility tree until a screen reader asks, so it names no focused element
  at all, and several native ones name something that is not the field being typed in.
  Command-V goes where the keyboard goes regardless. What is known about the focused
  element decides only whether to write first and whether there is a reason to refuse,
  and the one reason is a password: a field that says it is secure, or the system's secure
  input being on with no field that says it is ordinary text. `TextInserter.plan`.
- **A floating panel's shape is a mask image, not a corner radius.** Rounding the layer
  leaves the window a rectangle to the system, which then draws no shadow inside that
  rectangle and leaves four unshadowed corners. `NSVisualEffectView.maskImage` on the
  content view changes the window's own shape. It showed only after a change of size and
  only on the real screen.
- **Nothing that waits for a device runs on the main thread.** `AudioRecorder.begin` and
  `finish` do their waiting on the recorder's own queue, in the order asked. The
  indicator is shown before the microphone has opened and says so.
- **A microphone opened early keeps nothing.** It is opened when the key goes down, so
  that it is listening when the hold is understood half a second later. What it heard
  until then is dropped, a press that was not a hold closes it again, and a microphone
  whose owner would notice it being opened (Bluetooth, a phone) is not opened early.
- **The first question asked of the audio system is asked at launch.** It took 2.8 s to
  answer in the app, and the first recording used to be the one that waited.
- **The HUD must not take focus.** A recording indicator that activates steals focus from the
  app the user was typing in, and insertion then goes to the wrong place.
- **TCC grants are tied to the signing identity.** Ad-hoc signing (`-`) produces a new
  identity on every build, so Accessibility and Microphone grants are silently lost each
  rebuild. Use a stable self-signed certificate for local development;
  `Scripts/make-signing-cert.sh` creates one, and `Scripts/make-app.sh` signs with it when
  `CODESIGN_IDENTITY` is set.
- **SwiftUI's `@State` did not compile until Xcode was installed.** Under the Command Line
  Tools alone, a three-line file given to `swiftc` failed with `external macro implementation
  type 'SwiftUIMacros.StateMacro' could not be found`: they ship `libObservationMacros.dylib`,
  `libSwiftMacros.dylib` and the testing plugin, and no `SwiftUIMacros`, so `@State`, the
  macro forms of `@Binding`, `#Preview` and `@Entry` were hard compile errors. That is why the
  menu-bar shell is AppKit. With Xcode 27.3 the same file compiles (2026-12-16), and the
  indicator, the result panel and the settings window were written in SwiftUI on 2026-12-18,
  in `SayingTypeInterface`. The must-not-take-focus requirement is why each panel is still an
  AppKit `NSPanel` underneath, with SwiftUI drawing inside it. One thing learned doing it: a
  hosting view told to install no sizing constraints reports a fitting size of zero, so the
  panel asks SwiftUI for the size directly. Section 28 of the measurements.
- **What is shown when a sentence ends is a value, and a panel that is leaving can be
  called back.** `ResultPanel.Outcome.ending` says which of four things follows a
  dictation: nothing, a word in the indicator, a warning in it, or the result panel's
  short form. A sentence that went in gets the word and no panel, because the sentence
  is in the page and in the history. The word leaves by rising as it fades
  (`FloatingPanel.leave`), and two things about that were decided by what goes wrong.
  The panel is taken off the screen by the clock and not by the animation's ending. And
  `show` on a panel that is leaving replaces the animation with one of no duration,
  because an animation in flight goes on writing the window's frame and opacity, and a
  key pressed straight after a sentence would otherwise open on a panel half faded.
  Section 41.
- **A setting's explanation is closed until it is asked for, and where its parts
  stand was decided by what goes wrong.** Which explanations are open is in
  `SettingsNotes`, which the window owns and empties each time it opens
  (`SettingsWindow.opens(alreadyShowing:)`): the window is kept when it is closed, so
  SwiftUI's own state would have kept them open, and nothing about them is saved. The
  mark that opens one stands beside its switch and never inside the switch's label,
  because a disabled switch disables whatever is in its label, and "Raw", where three
  switches are greyed out, is where their explanation is wanted. A setting and its
  explanation are one row to the form, so no line is drawn between them. A warning is
  not one of these and is always in view. And a switch said the other way round from
  what is saved is a computed property over the saved one
  (`AppSettings.endsWithFullStop` over `dropsFinalFullStop`), so the key, the rule and
  a choice made before the wording changed keep their sense: the window's 句尾加句號
  **off** is `punctuation.final-full-stop` **on**. `SettingsTreeTests` reads the window
  as a screen reader is told it, inside the process, by an attribute that is not
  documented to allow it, and is skipped where that stops working. Section 55.

Platform code belongs in the app target, behind protocols the core can fake in tests.

## Toolchain

Xcode 27 is the active developer directory, with Swift 6.4. The build is SwiftPM only and
must stay that way; do not add a `.xcodeproj` or `.xcworkspace`. The one exception is the
phone app's, in `iOS/`, which the user allowed on 2026-12-24 for that folder only.

No environment needs setting. That was not true until 2026-12-16. The machine this was
developed on had only the Command Line Tools, and that install shipped stale Swift 5.10
`*.private.swiftinterface` files in `usr/lib/swift/pm/ManifestAPI/` and
`usr/lib/swift/pm/PluginAPI/`. The compiler prefers a private interface, so manifests and
build plugins compiled against the 5.10 API and then failed to link against the 6.4 dylib,
with `Undefined symbols: PackageDescription.Package.__allocating_init(...)` or `no such
module 'PackagePlugin'`. A mirror of those two directories with the stale files removed,
reached through `SWIFTPM_CUSTOM_LIBS_DIR`, worked around it. Installing Xcode made the mirror
unnecessary, and it and the scripts that built it are gone. If that error appears again, the
active developer directory has gone back to the Command Line Tools, and the fix is
`xcode-select` or reinstalling them, not another mirror.

Run tests with `./Scripts/test.sh`. Under Xcode it is plain `swift test`. With the Command
Line Tools alone, an incremental `swift test` intermittently planned the compile without the
testing macro plugin and failed with `plugin for module 'TestingMacros' not found` even when
nothing had changed. The failing plan was simply missing `-plugin-path`, which a clean build
includes, so the script passes it explicitly when it finds the Command Line Tools layout.
That error is also a red herring in the other direction: a genuine compile error in one run
can make the next incremental run report this instead of the real problem, so look
for an ordinary error first.

Two smaller ones. The enclosing directory name contains spaces, so `Package.swift` sets
`name:` explicitly and shell commands quote paths. And `Scripts/lint.sh` excludes
`Package.swift` from formatting, because `swift-format` hoists `import PackageDescription`
above the `// swift-tools-version:` comment, which SwiftPM requires to be the first line.

## Reference projects

Looped Whisper, Sumi, Sussurro, Psst Free, whisper.cpp and WhisperKit were studied for
architecture, UX and feature design: how a menu-bar dictation app handles push-to-talk and
permissions, how insertion into arbitrary apps is done in practice, and how a local Whisper
runtime structures model management and decoding options.

Their code is not copied into this repository, and code from different projects is never
blended. Read them, understand the decisions, then write a clean implementation. WhisperKit
is the one exception in kind, and only because it is an ordinary MIT-licensed dependency
consumed through its public API from a single target.

mlx-audio, MIT, joined the list for the Qwen3-ASR engine. Its Python implementation was
read to learn what the model is: the shape of the encoder, how audio is cut into chunks and
windows, the prompt, and which weights are quantised. It was then run beside this project's
Swift as the reference each stage had to agree with. No code came from it. What was learned
that its code does not say: that forcing the language makes the model write over silence,
and that the model's own `language None` is the usable signal. A Swift port of the same
model exists in another project. Its manifest was read, to see what depending on it would
bring, and its source was left unread, so that there was nothing to blend.

Typeless was named by the user on 2026-12-24 as the shape the phone app should have: an
app that is the place of control, with a keyboard a person switches on in the system's
settings. **Nothing of it was looked at then**: not the app, its screens, its code or its
own pages, and a search on 2026-12-25 found no page of theirs that says how its keyboard
reaches a microphone. One was found the next day, and is below. What was taken is that
sentence of the user's, and the phone section above is built from it and from Apple's
documentation. Its name, icon and look are not to be imitated.

On 2026-12-25 the user asked for that kind of keyboard to be looked into, and the kind
was read about, not the product. `docs/measurements.md` section 52 has the sources and
the quotations. **No code of any of these was read**; what was read is prose: Apple's
forum and documents, two help pages, three articles, a library's release note, and of
seven open-source projects the READMEs of five, an issue of one and a pull request of
one.

- From Apple's engineers on its forum: that a keyboard may open its own app and how,
  that nothing sends the person back but the system's own arrow, that opening needs Full
  Access, and that a keyboard cannot learn which app it is in. The way to open the app is
  a few lines an engineer posted there; what is written here will be this project's own.
- From Wispr Flow's help pages: that a product which records inside the keyboard keeps
  the trip to the app for when it cannot, that it types a sentence only if the person
  is back within seconds, and that it returns the person itself only when it can tell
  where they came from.
- From ezra (MIT), stella and verborra, which keep the app listening off the screen: that
  the app must hold a recording session for as long as it stands by, because one cannot
  be begun from the background; that they bound it by minutes; and from stella, typing
  at the cursor when the keyboard is still up and otherwise leaving the sentence behind
  a key for ten minutes, which is what `HandoffStore` did until the key's sentence was
  typed where it was asked for.
- From ios-keyboard-dictation, parakeet-keyboard and muesli-ios (all MIT), which record
  through a hidden web view in the keyboard: that it works where the keyboard's own
  recording is refused, what it costs, and that none of them has put it before App
  Review.
- From voicetype-keyboard: nothing that could be used; its README does not say how it
  records.
- From KeyboardKit, a library, by its release note of 2026-01-09 and an article about it
  of 2026-11-21, neither of them its code or its documentation: that it too began with
  the app opened once and kept connected, and went to the hidden web view when that
  appeared, marked as an experiment with the trip to the app kept behind it.

On 2026-12-26 the user, having made the trip to the app on their phone and not liked
it, asked how the product they had named has a microphone where its keyboard is, and
for that to be tried. **One page of Typeless's own was read that day and nothing else
of it**: the entry in its release notes for its picture-in-picture mode. Section 54 of
`docs/measurements.md` has the quotations, and what was read around them. **No code of
any of these was read either**: a pull request's or an issue's description, a README,
Apple's pages and one header of Apple's SDK.

- From Typeless's release notes: that the app stays off the screen behind a
  picture-in-picture window, and that the microphone is on only while the person
  speaks. That second sentence is the promise here already, and is why the shape was
  worth looking at.
- From type4me, by a pull request's description: that on a real iPhone the microphone
  opened from the background in under a tenth of a second with such a window up, the
  orange dot lit only while recording, with public calls. And that a private call tried
  before it crashed the phone's home screen, which is one more reason for public calls
  only.
- From dictus-ios, by an issue and a pull request: what the system's log shows of the
  audio session at rest and on a press, which is where setting it for playback and
  leaving it inactive between sentences comes from; that keeping the input open and
  muted instead quietens other apps' music for as long as it lasts; and that a refused
  start gives the same code the keyboard here was given.
- From utter, by a pull request: that without the window the app is suspended within
  seconds, and with it lasts its five idle minutes; and that another app's window takes
  this one's place.
- From chirp, by a pull request not run on a device: that the window can show a card of
  the app's own drawing in place of film, and that the system starts it only from a
  tap.
- From Apple's SDK header: that the video-call kind of window "must only be used when
  a video call is active". So the kind drawn from the app's own frames comes first,
  and the other is never used without the user's word for exactly that.
- From an Apple engineer's reply to a keyboard refused a recording: the question
  whether the keyboard was "indicating dictation support", which this one never did.

What this project adds that none of them describes: the app acts only on a request
that the keyboard left in the folder the two share, a few seconds old at most and good
for once, because a notification can be posted by any app; the keyboard goes on saying
that it is in front of somebody, and the app stops listening when it stops saying so;
and the window says what it is.

The window and the key were built on 2026-12-26, in this project's own code, once the user
had chosen that shape (backlog P3).

On 2026-12-28 the user asked for the press that finds the app not standing by to open
it, begin listening and come back by itself, and how the product they had named does
that. **Six descriptions were read, of five pull requests and an issue, and no changed
file of any**; `docs/measurements.md` section 71 has each with what was taken.

- From dictus-ios, by a pull request and an issue: that the system's record of whose
  keyboard was last up can name an app the person has left, and that the keyboard's
  own process number does not lie, so a name is believed only by its number; and that
  an app which leaves before its microphone is open is refused one from behind.
  **Not taken: waking the record in the keyboard by replacing a method as its program
  loads.**
- From openwhispr, by a pull request: that the app itself can read that record, and
  that every unpublished name should be looked up before it is used.
- From pulpo, by a pull request tried in a simulator only: that the call which opens
  an app by its identifier is passed over while the caller is still coming forward,
  and that a browser comes back with its field not in use.
- From typr, by a pull request its author had not compiled: the order of the ways
  back, and which places close when they are left.
- From blurt, by a pull request: one person's reading of the named product's log, that
  it opens the other app again by identifier once its window is up. Nothing of that
  product itself was looked at.

What this project does that none of them describes: the other app's name is never in
an address or a file, and is learnt in the app, where three of them pass it from the
keyboard in the address; a name is believed only when both process numbers are known
and equal; nothing unpublished is touched until a trip first needs it; and the
recording a trip begins is ended, its sentence kept, when no keyboard says within eight
seconds that it is there for it.
