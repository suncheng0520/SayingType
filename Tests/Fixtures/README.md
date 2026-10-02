# Fixtures

Acceptance cases are data, not code, so the CLI, the test suite and any other agent all
exercise the same cases. One YAML file per case in `acceptance/`.

```yaml
name: books-and-concepts        # also the test name, used with swift test --filter
mode: correct                   # raw | correct | polish
profile: writing                # which rules/*.yaml layer on top of default
dictionaries:                   # load order; later wins
  - global
  - books
  - people
  - projects/camus
requires: []                    # capabilities the case needs: phonetic, llm, asr
input: |
  ...
expected: |
  ...
forbidden:                      # substrings that must NOT appear in the output
  - "卡夫卡"
notes: |
  why this case exists and what it is guarding against
```

Two invariants every case is checked against, whatever it asserts:

1. Idempotence. Running the pipeline on its own output must return that output unchanged.
2. No invention. The output must not contain content absent from the input except for
   canonical forms and punctuation the dictionary and rules are allowed to add.

`requires` lets a case be skipped rather than failed when a capability is not built yet.
A case with `requires: [asr]` needs a model download and is excluded from CI.

Audio fixtures under `audio/` are generated, not recorded, so the repo stays small and the
cases stay reproducible:

    say -v Meijia -o case.aiff "<sentence>"
    afconvert -f WAVE -d LEI16@16000 -c 1 case.aiff case.wav

Verify duration after synthesising. Some installed voices, including Eddy and Flo, silently
emit a 0.01 second file.
