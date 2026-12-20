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

## Modules

Use `-L` to search a directory for filters and JSON data. For example, with
`def twice: . * 2;` in `lib/math.jq`, this prints `12`.

```sh
dialectsh-jq -L lib -n 'import "math" as m; 6 | m::twice'
```

Use `include "math";` to call `twice` without a prefix. A data import such as
`import "prices" as $p;` reads the values in `prices.json` into an array.
`"math" | modulemeta` returns the metadata, dependencies and definitions.

The command searches explicit directories in order, defaulting to `$HOME/.jq`.
A relative `search` string in import metadata is resolved from the importing file.
Automatic startup filters and executable-relative default paths are outside this subset.

## Measured

- The [compatibility suite](https://github.com/dialectsh/dialectsh-tests) matched all 629 recorded
  jq 1.8.2 results with the release build.
- The project's differential checks against jq 1.8.2 found 596 matches, five explicit refusals,
  two known host library differences and zero mismatches. These checks compare stdout, exit status
  and whether stderr is empty.

## Known differences

- When `--stream` input is cut short, only the error comes out, not the events before it. `--stream` also sees a
  repeated object key only once, and is much slower than jq's.
- Some syntax diagnostics differ, including file names and positions in imported filters.
- Case-insensitive regex matching folds one character to one, so `"ß" | test("ss"; "i")` is false here and true in
  jq.
- `"1969-12-31T23:59:59Z" | fromdate` gives -1 here. jq 1.8.2 reports an error for that one second.
- A zero-width regex match inside a multi-byte character is not reported: `"é" | [match(""; "g")]` gives two
  matches here and three in jq.
