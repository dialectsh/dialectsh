# jq

**Status: experimental.** `dialectsh-jq` runs jq 1.8 filters.

```console
$ dialectsh-jq [options] FILTER [file...]
$ echo '{"a":[1,2,3]}' | dialectsh-jq '.a | add'
6
$ cat in.jsonl
{"name":"a","tags":["x","y"]}
{"name":"b","tags":[]}
$ dialectsh-jq -c 'select(.tags | length > 0) | {name, n: (.tags | length)}' in.jsonl
{"name":"a","n":2}
```

A link named `jq` runs the same mode. Inside a dialectsh script, `jq(value) { filter }` runs a filter on a value
(see the [tour](../tour.md#blocks-other-languages-inside-a-script)).

## What works

- The jq language and its standard library: paths, `reduce` and `foreach`, `limit` and `until`, `label`/`break`,
  `try` and `?`, `$__loc__`, `getpath`, `setpath` and `paths`.
  `skip` and `nth` preserve generator paths. For example, `del(nth(1; .[] | select(.ok)))` deletes the second match.
- The formats `@base64`, `@uri`, `@csv`, `@tsv`, `@sh` and `@html`.
- Dates include `strptime`, `strftime` and `mktime`. `now` returns seconds since the Unix epoch, including fractional seconds.
- `input` and `inputs` can read a complete newline-terminated multiline value from an open pipe.
  `input_line_number` counts newlines through the input piece that completes the value.
- `--stream` emits events after each complete value is read, so memory grows with the value.
  `--stream-errors` error events are refused.
  Flat objects with a million keys support `keys_unsorted`, `tostream` and `--stream`.
- Numeric literals compare by decimal value, including in `unique` and `group_by`. Arithmetic uses doubles.
- The options `--arg`, `--argjson`, `--slurpfile`, `--rawfile`, `--args`, `-n -r -j -a -c -s -e -S`, `--tab`,
  `--indent` and `--seq`. With `-r --seq`, only JSON outputs get the record separator. Raw strings omit it.
  When a record separator follows whitespace in an unfinished array or object, `input` and `inputs`
  skip that record and continue with the next one.
- Regular expressions, on PCRE2 rather than Oniguruma.

## Measured

Measured on 2026-12-13 against jq 1.8.2, with the development build of the 0.1 code, on an openSUSE Tumbleweed host:

- jq's own upstream test files: 595 of 629 pass (`jq.test` 516/550, `onig.test` 47/47, `base64.test` 10/10,
  `uri.test` 20/20, `optional.test` 2/2). 16 of the 34 failures use modules, which are refused.
- 601 differential cases, written by this project, each run under jq 1.8.2 and dialectsh-jq, comparing stdout, the status and whether
  stderr is empty: 593 identical, 6
  refused with a message, 0 with a different result, and 2 known differences where jq's answer comes from the host's
  C library (`yn` on extreme arguments, and `strptime` with `%j`).

The commands, from the harness directory: `sh t/jq/jqtest.sh` and `bash t/jq/diff.sh`. The harness is not in this
repository; it is in the compatibility repository, [dialectsh/dialectsh-tests](https://github.com/dialectsh/dialectsh-tests).

## Refused

```console
$ dialectsh-jq -n 'import "foo" as f; 1'
jq: error: not supported by dialectsh's jq: modules (import)
```

Modules (`import`, `include`, `modulemeta`) are refused.

## Known differences

- When `--stream` input is cut short, only the error comes out, not the events before it. `--stream` also sees a
  repeated object key only once, and is much slower than jq's.
- Some compile-error texts differ: escape errors in string literals, and invalid characters.
- jq's depth limits ("Path too deep", `<skipped: too deep>`) are not reproduced. Values nested deeper than 10,000
  levels behave differently.
- Case-insensitive regex matching folds one character to one, so `"ß" | test("ss"; "i")` is false here and true in
  jq.
- `"1969-12-31T23:59:59Z" | fromdate` gives -1 here. jq 1.8.2 reports an error for that one second.
- A zero-width regex match inside a multi-byte character is not reported: `"é" | [match(""; "g")]` gives two
  matches here and three in jq.
