# nu

**Experimental in 0.1.** `dialectsh-nu` covers a subset of Nushell 0.117.
The [Known issues section of the changelog](../../CHANGELOG.md#known-issues) lists known gaps.

```console
$ dialectsh-nu script.nu args
$ dialectsh-nu -c '[3 1 2] | sort | each {|x| $x * 10 } | to json -r'
[10,20,30]
```

`dialectsh --dialect nu` does the same. There is no interactive nu prompt: started at a terminal with no script,
`dialectsh-nu` says so and exits with status 2.

## What works

- `let`, `mut` and `const`;
- `def` with typed and optional parameters and flags, and `def main` with subcommands.
  An untyped script parameter reads `true` and `false` as booleans. Use `string` to keep the text.
- closures, records, lists and tables, cell paths, and ranges, including infinite ones;
- string interpolation, nu's operators and number rules, and units (`1kb`, `2min`);
- `try`/`catch` and `match`;
- many of nu's built-in commands: the list, table, string, math, path, date and format commands (`where`, `each`,
  `sort-by`, `group-by`, `from json`, `to json`, `from csv`, TOML, …), and `ps` and `kill`;
- `source`, `source-env`, `module`, `use`, `export`, `hide` and `overlay`, with files and inline modules, and the
  `std/math` module of nu's standard library.

Pipelines of values are lazy streams. On a range, `into string` converts each number as it is read.
For example, `1..3 | into string | str join ","` gives `1,2,3`.
The `-d` option accepts 0 to 65,535 decimal places. It preserves all digits of an integer
and formats large finite floats such as `1e308` without overflowing.
`into string` rejects binary values. For UTF-8 bytes, use `decode utf-8`.
On a stream of records, column operations such as `get name`, `select name`,
`reject name`, `rename`, `insert`, `default`, `into int qty` and `str trim tag` can feed `first` without reading
the whole input. So can `find`, `split column`, `flatten`, `chunks`, `window`, `drop nth`, `select` by row number
and `slice` with nonnegative bounds. `chunk-by` reads through the first row of the next group.
For example, `1.. | each {|x| $x} | into string | str length | first 2` returns two lengths.
Column conversions also run on demand for stored tables. `$rows | into int qty | take 1`
converts only the first row.
On a stream, `math ceil`, `math floor`, `math round`, `math ln`, `math log`, `math exp`, `fill` and
conversions to duration, binary, filesize and datetime also work one item at a time.
The same holds for `path basename`, `path dirname`, `path parse`, `path split`, `path relative-to`,
`path expand`, `path exists`, `path type`, `ansi strip`, `hash md5` and `hash sha256`.
`split words` and `split chars` produce a list for each string. `lines` splits each string independently,
keeping blank lines without adding a separator between files.
`insert`, `update` and `upsert` at a row index can pass rows on without waiting for the end of the stream.

`to text`, `to csv` and `to tsv` can feed `lines | first` from an unbounded row stream.
`to text` also streams an open-ended range directly. For example, `1.. | to text | lines | first` gives `1`.
CSV and TSV use the stream's columns or, if unknown, the first row's keys. A new column in a later row
is an error. For a finite stream with varying columns, use `collect | to csv` to include all the keys.

`zip` can pair a finite input with a longer stream from a closure.
`[1 2] | zip {1..} | to json -r` gives `[[1,1],[2,2]]`. Sorting and slices with
negative bounds need the whole input. An external command in a pipeline receives its input as text.

With piped items, `generate` passes the item and state to its closure and stops when input ends
or the result omits `next`. An omitted or null initial state uses the second parameter's default
if it has one. Without input the closure receives just the state.

## Reading and saving files

`open` accepts a piped filename, multiple paths or an unquoted glob. For example, `open *.csv | get id` reads
the IDs across files. With multiple files, `open` checks for missing paths, directories and missing read
permission before returning any rows. It decodes each file on demand. A visible `def "from abc" [] { … }`
can decode `.abc` files. Dotenv files such as
`.env.local` accept simple `KEY=value` lines, blank lines and whole-line comments. Use `open --raw` for quoted
values, escapes or interpolation.

CSV and TSV require UTF-8 and a consistent field count, even with an unnamed column. A final `""`
counts as one empty field even without a newline. A lone carriage return outside quotes ends a row.
`from csv` and `to csv` take a single-byte separator and default to comma for a missing or null separator.
`from csv` also accepts four hexadecimal digits for that character, such as `002C` for comma.
JSON decoding requires UTF-8 and accepts a leading byte order mark. A single JSON
record must be wrapped in a list before sorting by a field.

`save --force` creates missing parent directories. Before writing, `save`, output redirections and
`into sqlite` check the destination against the files Nu reads in the pipeline. A matching resolved
path or device and inode pair prevents the write, including through symbolic links and hard links.
This applies to appends and overwrites through most intervening commands; the exceptions are listed under Known issues in the changelog (for example `do -i { take 1 }`), so write to a separate file when in doubt. It includes inputs
that `first` leaves unread, as in `open a.csv b.csv | first 1 | save -f b.csv`.
When a redirection to an existing regular file has to wait for lazy reads, Nu buffers the output
in a temporary file and holds the original destination open. A later `cd` or rename cannot
redirect those bytes to a different file. For example,
`glob *.log | each {|p| open --raw $p} e> errors.log | str join` checks the original path and
file identity again when the stream ends or closes. If the pipeline read `errors.log`, the write
fails and the log stays intact. Ignoring a conversion error or a failed type check with `do -i`
keeps the input protected, including files opened inside the block. This holds when a lazy
conversion fails and when you bind the failed result to a variable. After an ignored conversion
error, even `compact | collect` cannot authorize a rewrite of the input file.
If you collect the rows first, `do -i { into int id }` returns null for a row whose
ID string cannot be converted to an integer and keeps the other rows. For example,
`open data.json | collect | do -i { into int id } | compact | save -f data.json`
keeps the rows whose IDs converted successfully.
Rows missing `id` also become null. The same per-row handling applies to `into float id`,
to a list of strings piped to `into int` or `into float`, and through `select id?` inside the block (plain `select id` over a row missing `id` makes the whole result null).
It also applies to `into bool id`, `into datetime id`, column updates and ordinary `each` closures.
A later `where`, `insert`, `reject`, `rename` or `get` inside the block can still pass on the valid rows.
If an error discards the whole block result, as in `do -i { into int id | sort-by id }` with an invalid
ID, the input stays protected even after an earlier `collect`.

With an external command, `o> out e>|` sends stdout to `out` and pipes stderr to the next command.
This also works through `do`. To capture both output streams and the exit code, use
`do { ^printf hi | ^cat } | complete`. This also captures diagnostics written by an upstream
command before its first byte of stdout. For `do { … } | complete`, the capture includes stderr
from earlier external commands in the block, unless one of them fails (see Known issues in the changelog). When the pipeline starts with `do { ^command }`,
`complete` reads stderr through a pipe until the last writer closes it. For the same block,
`o+e>|` sends stdout and stderr through one pipe in write order. Both rules also apply when
the pipeline starts with `do $job` and `$job` holds a single external command in a closure
without redirections. Blocks with multiple commands buffer stderr for `complete` in
a temporary file. A relative `TMPDIR` for that file is resolved
from the starting directory. The stderr capture limit is 64 MiB.
An empty file piped from `open --raw` sends zero bytes to an external command.
Piping external output directly to `into binary`, `encode base64`, `hash md5` or `hash sha256`
preserves every byte, including a final LF or CRLF.
`describe` closes an external byte stream without draining it and finishes pending redirections.
`print` with arguments does the same for an unused byte or row stream piped to it.
An unused stream closes when the block returns, as in `do { print done }` or `do { "done" }`.

To rewrite the file intentionally, use `open stock.csv | collect | sort-by id | save -f stock.csv`
or finish the read first with `let rows = (open stock.csv | sort-by id); $rows | save -f stock.csv`.
Inside `do`, you can collect the incoming rows with
`open stock.csv | do { collect | sort-by id | save -f stock.csv }`
or bind them with `open stock.csv | do { let rows = $in; $rows | sort-by id | save -f stock.csv }`.
The same rules apply in custom commands and when more statements follow the save.
A command can print `($in | length)` before collecting `$in` to rewrite the file.
After discarding a failed lookup such as `do -i { $in | get note }`, you can still bind the
original `$in`. After a separate `try` statement reads a file, you can reopen and collect it.
After `try { $in | get note } catch { print missing }`,
use `$in | collect | sort-by id` to sort all the rows. A bare `collect` cannot reuse a row stream
that an earlier statement took, even if it read only the first row or ignored a lookup error.
Collecting unrelated rows or collecting a single item inside `each` leaves the outer input protected.
For a single decoded JSON array, `save` also accepts a fully materialized list, as in
`open rows.json | sort-by id | save -f rows.json`. A row stream such as `open rows.json | take 1`
still needs `collect` before saving to the same file. A single JSON, TOML or YAML record can be
rewritten as a completed record, as in `open config.toml | upsert id 3 | save -f config.toml`.

TOML offset timestamps retain their instant, fractional seconds and offset through record edits, with four-digit years including `0001`.

YAML output preserves scalar whitespace and trailing newline counts, using explicit block indentation or quoting
where needed. TOML local dates, local times and local datetimes retain their unquoted TOML kinds through record
edits, including inside arrays and nested records. Nu reads a local date as midnight UTC and a local
datetime as UTC. Both support datetime arithmetic, comparisons and `format date`. For example,
`d = 2024-01-02` gives `"2024-01-02T00:00:00+00:00"` in JSON. A time without a date keeps its text
in JSON, reports `string` under `describe` and compares as text. For a time alone, `format date` and
`into datetime` use today's date in the local zone by default. YAML output preserves the local text
of all three kinds.

Type inference can remove leading zeros from IDs. To read all fields as text, use `open --raw stock.csv | from csv --no-infer`.

After `open --raw stock.csv | into string` or `open stock.csv | get tag | str join ","`,
`describe` reports `string (stream)` and `take` rejects the text.

## Working with values

- On a scalar or record, `par-each` runs the closure once and returns its result directly.
  A one-item list still gives list output. With no input, the closure does not run.
- `seq` requires numbers. Convert a count from the environment with `seq 1 ($env.COUNT | into int)`.
  Each value is the start plus the step times its index. `seq 0 0.01 1` yields 101 values through `1.0`.
- `sort -n` and `sort-by -n` compare digit runs in numbers and strings together.
  For example, `[11 "3" 2 "10"] | sort -n | to json -r` gives `[2,"3","10",11]`.
- `select ...[]`, `find ...[]` and `get` with no arguments preserve the input. A spread passed to `get`
  always returns a list, even for zero or one path. `select 1 0 1` returns rows 0 and 1 once each, in input order.
- An `insert` closure at a list index receives the element there, or null at the end. When inserting a column,
  the closure receives the row as both its argument and `$in`. An empty cell path addresses the whole row.
  `select` gives it an empty column name and `reject` leaves the row intact.
- `rename` and `transpose` require string column names. `rename --column` takes a nonempty record of new names.
- `join` requires each nonempty side to have its key in at least one current row. A row missing its key
  is unmatched. Two explicit null keys match. `--prefix` and `--suffix` apply to all right columns
  except a shared key already present on the left. Null options act like omitted options.
  If a name is taken, `join` appends underscores until the name is free.
- `find` searches multiline text by line. Plain terms match substrings in text and whole numeric or Boolean cells.
  In `find -r`, `^` anchors highlighting to the start of the subject.
- `split row --number` limits the number of pieces even for an empty separator. Zero yields no pieces.
  A null limit leaves the number unrestricted. `split column` discards parts beyond the supplied names.
- `columns`, `values` and positional `merge` require records throughout a table. `merge` keeps the
  input row count and adds fields from matching positions in the second table. `split column` requires
  strings and distinct column names. A list of path components for `path join` must contain only strings.
- `transpose --as-record` returns a record when the result has one row. With indexing enabled, `table`
  uses an existing `index` column as the row labels.
- `default 0 a.b c` fills missing or null cells at both paths. A closure literal runs only if needed.
  A closure held in a variable is itself the default value.
- With column names, `is-empty` tests whether all the selected cells are null. `is-not-empty` is its inverse.
  `compact qty` drops null rows and rows with missing or null quantities.
- `group-by` omits null keys in record output. With `--to-table`, a required path keeps a null group and
  an optional path such as `team?` skips it. Applying that path to a number is an error. Table groups
  combine dates at the same instant and treat positive and negative floating-point zero as equal.
- `sort --values` orders a record by field value. `uniq -i` and `uniq-by -i` fold Unicode case for string
  comparisons, including strings inside records and lists. They keep the first spelling by default.
  Field names remain case-sensitive. Numbers and strings stay distinct.
- Math commands such as `math sum qty` aggregate named table columns. Without column names, `math min`
  and `math max` compare whole values in a mixed list of records and scalars. On a list of records they
  work column by column. Other aggregates such as `math sum` and `math mode` reject mixed rows.
  On a record, `math sqrt x` changes only `x`. The `math` subcommands `abs`, `ceil`, `floor`, `round` and `sqrt`
  also accept ranges and transform named columns one row at a time. Filesizes and durations keep their units
  under `math abs`, `math avg`, `math ceil`, `math floor` and `math round` without precision.
- `str length --utf-8-bytes` counts bytes. A single `str substring` index must be an integer.
  In a `str replace -r` replacement, `$$` gives a literal dollar sign.
- `to json --indent` takes a nonnegative integer and defaults to two spaces for null. `exit` defaults to status 0 for null.
- `into datetime --format` reads a wall-clock time in the local zone unless the input or `--timezone`
  specifies a zone. For local times, a repeated hour selects the earlier instant and a skipped time
  moves forward by the length of the gap.
- `into bool` converts a list of supported values to a list of booleans. It rejects null.
- `url parse` takes a URL string. For a record field, use `get site | url parse | get host`.
  For HTTP and HTTPS URLs, it encodes Unicode host labels as Punycode, resolves dot segments
  and percent-encodes non-ASCII path bytes. It replaces invalid UTF-8 in decoded query parameters with
  `�`. Host handling does not include full IDNA mapping and normalization.
- `encode utf8` converts a string to bytes and rejects lists. `decode` reads UTF-8 by default and accepts `utf8` and `utf-8`.
- Use `help NAME`, `NAME --help` or `NAME -h` for a built-in command or keyword, including multiword names
  such as `export def`. The catalog includes commands that dialectsh cannot run. For example,
  `version --help` shows usage and `version` is refused. Defining `help` changes explicit calls to it.
  Built-in commands still use their own help for `--help` and `-h`.
- `help into datetime` shows date formats and options. For example, `"2024-02-29T12:00Z" | into datetime | format date "%T %z"`
  prints `12:00:00 +0000`. Use `date to-timezone Europe/Prague` to change the zone.

## Measured

nu-conformance, a community test suite for the nu language (not a Nushell project), run unmodified at its nu 0.117
level: 1,441 of 1,441 tests pass (measured 2026-12-13, development build of the 0.1 code, openSUSE Tumbleweed host).

The suite tests the language: parsing, types, operators and errors. It is not a measure of how many real nu
scripts run, and many of nu's commands are not built.

The command, from the harness directory: `python3 -I t/nu/conf.py`. The harness is not in this repository; it is
in the compatibility repository, [dialectsh/dialectsh-tests](https://github.com/dialectsh/dialectsh-tests).

## Refused

A nu built-in that is not implemented stops the script, with status 1, before anything runs:

```console
$ dialectsh-nu -c 'http get x'
Error: nu::parser::error

  x unsupported: nushell command 'http get' (a nu 0.117 built-in that this nu does not implement yet; run the script with the real nu)
   ,-[source:1:1]
 1 | http get x
   : ^^^^|^^^
   `----

```

Among the commands not implemented are `http`, `random`, `input`, `watch`, `tee`, `version` and `help commands`.
Also refused: the rest of nu's standard library (`use std/log`, `use std/assert`, …), `plugin use`, a `module`
without a block, and changes to `$env.config` settings that would change what a script prints. `try` does not catch
a refusal.

## Known differences

- At the end of a script, lists and records are printed as one-line nuon (`[a, b]`), not as nu's bordered tables. A
  table piped into an external command does get nu's bordered text.
- `par-each` keeps the input order.
- Error values carry nu's `msg` (and `exit_code`), but the rendered error text is not nu's.
- `help` for nu's own commands has no examples section. Subcommand lists include the implemented commands
  and visible custom subcommands. For `table`, the only theme is `rounded` and `--index` accepts `true` or `false`.
- A date put into a string prints as ISO 8601, not RFC 2822.
