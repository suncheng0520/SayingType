# Rules

Deterministic post-processing, expressed as data rather than code so that a rule can be
read, disabled and unit-tested without a rebuild.

`default.yaml` always applies. One of `writing.yaml`, `coding.yaml` or `chat.yaml` layers on
top, chosen by the active profile.

## What rules are for

Speech recognition returns text that is correct in content but wrong in form. Measured on
this project's own fixtures, a single sentence came back with half-width commas next to
full-width periods, and with Simplified characters mixed into Traditional output. Fixing
that is formatting, not editing, and it is what rules do.

Rules handle punctuation width, spacing between Chinese and Latin text, number and date
formatting, and profile-specific behaviour such as keeping punctuation half-width inside
code. They join an acronym that was written one letter at a time. Optional, off by default,
they can also drop spoken fillers and write a stutter once.

## What rules are not for

A rule may not change which words the user chose. The line is easy to cross by accident, so
the repository's first acceptance case is built around exactly that trap.

The user says:

    我昨天讀奧德賽跟鼠疫，我覺得卡繆對荒謬的處理跟異鄉人有點不同。

and the expected output turns the first 跟 into 和 but leaves the second one alone:

    我昨天讀《奧德賽》和《鼠疫》，我覺得卡繆對「荒謬」的處理跟《異鄉人》有點不同。

A rule that replaces 跟 with 和 wherever it appears looks like tidying and is actually an
opinion about the user's sentence. It breaks the second clause, where 跟 joins a verb phrase
to a title rather than joining two items in a list.

The distinguishing feature is structural. The first 跟 sits between two dictionary spans
that are both book titles. The second does not. This is the reason the pipeline
carries annotated text with spans rather than a plain string, and the reason rules can match
on the category of a neighbouring span.

Any new rule that rewrites a word rather than its formatting needs that kind of structural
condition, plus a fixture proving it leaves the near-miss case untouched.

## Invariants

- **Idempotent.** Applying the rule set to its own output changes nothing. Every rule is
  tested for this, because a rule that keeps firing turns a dictation tool into a loop.
- **Order-independent where possible, explicitly ordered where not.** Rules apply in file
  order. Two rules that fight over the same span are a conflict, and the engine reports it
  rather than letting the last one win silently.
- **After the dictionary, unless it says so.** A rule with `beforeDictionary: true` runs
  first, for putting a word back together that the dictionary can then find. It may not
  ask about dictionary spans, and it leaves what the dictionary finds without it.
- **Span-safe.** A rule may not edit text inside a span the dictionary produced. The
  dictionary layer outranks the rule layer.
- **Attributable.** Every edit records the id of the rule that made it, so the interface can
  show what changed and the user can revert one edit without reverting the rest.
