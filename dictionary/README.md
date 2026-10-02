# Dictionary

One file per category. The top-level key names the category, and that name becomes the
`category` of every span the resolver produces, which is what rules match on.

```yaml
books:
  - canonical: "《奧德賽》"     # what gets written
    aliases:                   # what the user might say, or what ASR might hear
      - "奧德賽"
      - "奧德塞"
    match: phonetic            # exact (default) | phonetic
    note: "Homer"              # optional, for humans
```

Load order is `global.yaml`, then the topic files, then everything under `projects/`.
Later entries win on conflict.

`match` controls how aggressively an entry may be matched:

- `exact` (the default) substitutes only on a verbatim alias hit. Safe, silent.
- `phonetic` additionally allows a pronunciation-based match. Use it for distinctive
  multi-syllable terms. Do not use it for short terms that collide with common words:
  `鼠疫` sounds like `數億` and `樹葉`, so silently rewriting on sound would change what
  the user actually said.

Matching a canonical form is a no-op, so resolution is idempotent: running the resolver on
its own output must not produce `《《奧德賽》》`.

Aliases marked `# observed` were produced by a real WhisperKit run on synthesised Taiwanese
Mandarin audio, not guessed.
