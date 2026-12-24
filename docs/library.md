<!-- SPDX-License-Identifier: MIT -->
# dialectsh script library

This page lists the library of dialectsh script 0.1, a research prototype, so that you can find its main functions,
objects and methods; the [tour](tour.md) shows the language around them. The library will change in 0.2. Most of it
is methods on values (`"abc".sha256()`, `0.utcText()`) or members of a few prelude objects (`File`, `math`,
`Random`, `http`). Calling an object such as `http` or `math` as a function reports the call's script line.
An unknown name or method stops the script; for common Kotlin and sh names the message names the dialectsh form. Every
example was run with the 0.1 build; the output shown is what it printed.

## Output and values

- `println(a, b, …)` and `print(…)` write values joined by a space; `eprintln` and `eprint` write to standard error.
- `"%-5s %3d".format(a, b)` is printf-style text; `x.toString()` works on any value, `x.toJson(indent = 2)` on values JSON can hold (for a File, write `f.path`).
- `assert(cond, "message")` raises an error when `cond` is false; `repeat(n) { i -> … }` runs a block `n` times.
- `uuid()` and `uuid7()` give v4 and v7 UUIDs; `urlEncode(s)` and `urlDecode(s)` handle one URL component.
- `isTty("stdout")` tells whether a stream is a terminal; `readSecret("Password: ")` reads a line without echo.

## Strings

| Methods | Meaning |
| --- | --- |
| `length`, `byteLength` (properties) | characters, UTF-8 bytes |
| `trim lowercase uppercase padStart padEnd repeat reversed split lines substring take drop` | the usual |
| `trim("-", "_")`, `trimStart(…)`, `trimEnd(…)`; `split(sep, limit = 2)` | those characters off the ends; at most 2 pieces |
| `substringBefore substringAfter substringAfterLast removePrefix removeSuffix` | cutting at a delimiter |
| `contains startsWith endsWith indexOf isEmpty isBlank matches(re)` | tests |
| `replace(old, new)`, `replaceFirst`, `toRegex()` | the pattern is text or a `re { }` regex |
| `toInt() toInt(radix) toIntOrNull() toDouble() toRational()` | numbers from text |
| `md5() sha1() sha256() sha512()`, `crc32()` | lower-case hex digests; an Int |
| `toBase64() toBase64Url() toHex()`; `fromBase64() fromBase64Url() fromHex()` | encode to text; decode to `Bytes` |
| `toBytes()`, `prependIndent(s)` | UTF-8 `Bytes`; an indent before every line |

`digest(alg, x)` and `hmac(alg, key, msg)` give `Bytes`; `alg` is one of `md5 sha1 sha224 sha256 sha384 sha512
sha3-224 sha3-256 sha3-384 sha3-512`. `Bytes` (`Bytes.of(…)`, `toBytes()`, `readBytes()`) has `size`, `b[i]`,
`toText()`, `toHex()`, `toBase64()`, the hash methods, `slice(range)` and `equalsConstantTime(other)`.

A regex is `re { … }` (PCRE2) with `find(s)` (a match with `value`, `start`, `end`, `groups`, or null; a pattern with
named groups, `(?<year>\d+)`, also gives `m.named.year`), `findAll(s)`,
`matches(s)` (the whole string), `containsMatchIn(s)` (anywhere), `replace(s, to)`, `replaceFirst` and `split(s)`.

```kotlin
println("abc".sha256().take(16), "hi".toBase64(), "aGk=".fromBase64().toText())
println(hmac("sha256", "key", "msg").toHex().take(16), "ff".toInt(16))
println("a,b;c".split(re { [,;] }), re { \d+ }.findAll("1 22 333").map { it.value })
```

```text
ba7816bf8f01cfea aGk= hi
2d93cbc1be167bcb 255
[a, b, c] [1, 22, 333]
```

## Numbers and math

The prelude has `abs(x)`, `min(a, b)`, `max(a, b)`, `pow(x, n)` and `ln(x)`. The rest is in `math`: `math.PI`,
`math.E`, `math.sqrt exp log10 log2 sin cos tan asin acos atan atan2 hypot cbrt` (Doubles), `math.floor(x)` and
`math.ceil(x)` (exact for an exact number), `math.gcd(a, b)`, `math.lcm(a, b)`. `math.sign(x)` returns an `Int` for
an exact number and a `Double` for a `Double`. There is no `math.round` and no
`math.random`. Number methods: `toInt() toDouble() roundToInt(mode) decimal(n) floorDiv(b) mod(b) coerceIn(a, b)
toString(radix)`; `a div b` divides toward zero. Modes: `"half-up" "half-even" "floor" "ceiling" "down" "up"`.

Random numbers: `Random.nextInt(a, b)` (from `a` to `b - 1`), `Random.nextDouble()`, `Random.nextBoolean()`;
`Random(seed)` is a source with the same methods that repeats its numbers; `xs.random()`, `xs.shuffled()`,
`xs.shuffle()`. `SecureRandom.nextInt(a, b)`, `SecureRandom.bytes(n)` and `SecureRandom.token(n)` use the system's
random source.

## Collections

The [tour](tour.md#collections) covers lists and maps. Main list methods: `size`, `map filter forEach any all count
find sum sumOf max min maxBy minBy sorted sortedBy sortedDescending reversed distinct groupBy associateBy chunked
windowed zip flatMap fold reduce joinToString take drop first last firstOrNull lastOrNull getOrNull add addAll remove removeAt
contains indexOf`. Maps have `size`, `keys`, `values`, `entries`, `m[k]`, `get`, `getOrDefault`, `getOrElse`, `getOrPut`, `containsKey`,
`put`, `putAll`, `remove`, `isEmpty`, `toSortedMap`, `copy`, and `forEach`, `map`, `filter`, `mapValues`, `mapKeys` and `count` with
`{ k, v -> }`; with one parameter (or `it`) these get the entry `[key: k, value: v]`, also for a stored lambda. For
`any`, `all` and `none` use `m.entries`. There are no sets: use `distinct()` or a map's keys.

`add(x)` and `addAll(xs)` append. `add(i, x)` and `addAll(i, xs)` insert at index `i`. Both methods reject extra arguments.
For a data class, pass changes to `copy` as named fields or a single map.

## Files

`File(path)` is a path and its IO; `File("a") / "b"` joins. Properties: `path`, `name`, `extension`,
`nameWithoutExtension`, `parent`, `isAbsolute`.

| Methods | Meaning |
| --- | --- |
| `readText() readLines() readBytes() lineSequence()` | read; `lineSequence()` is lazy |
| `readJson() readJsonLines() readYaml() readToml() readIni() readXml() readCsvTable()` | read and parse |
| `writeText(s) writeLines(l) writeBytes(b) appendText(s)`, `useWriter { w -> w.println(x) }` | writes replace the file atomically by default; `appendText` writes in place |
| `exists() isFile() isDirectory() size() lastModified() stat() setMode("644")` | facts |
| `listFiles() walk() glob("**/*.c")` | entries; everything below (a Sequence); a pattern |
| `mkdirs() touch() delete() deleteRecursively() copyTo(dst) moveTo(dst) copyRecursively(dst)` | change |
| `absolute() realpath() relativeTo(dir) resolve(s)`, `sha256()` and the other hashes | path forms; digests |

The prelude's `glob("*.c")` gives paths as text. A pattern ending in `/` matches existing directories only and keeps
the trailing slash, including ordinary patterns such as `*/cache/`.
Filter results with `dir.listFiles().filter { it.extension == "tmp" }`. Neither `listFiles` nor `glob` takes a block.

`delete`, `deleteIfExists`, `deleteRecursively` and `deleteOnExit` take no block. Use `if` for conditional deletion.
`deleteOnExit()` registers only an existing entry and does nothing for a missing one.
Both recursive removal and exit cleanup refuse paths ending in `/.` or `/..`.

`copyRecursively` copies regular files, directories and symlinks (as links). It refuses special files such as FIFOs.
A destination ending in `/` requires a directory source. The copy refuses to write a file or directory through
a symlink at or below the destination root, including a root spelled `backup/.`. It keeps one directory descriptor
per level during descent. With `overwrite = true`, a source symlink can replace a destination symlink atomically.
Each file commits separately.

`File.createTemp(prefix = "x", suffix = ".txt")` and `File.createTempDir()` create temporary entries.
`File.withTempDir { d -> … }` removes its directory when the block ends if it still occupies the original name.
Cleanup failure raises `IOFailure` unless the block already failed, in which case the block's error takes precedence.

`useWriter("gzip", level = n)` accepts levels 1 through 9 and rejects other levels before opening the file
or calling the block.

```kotlin
File.withTempDir { d ->
  val f = d / "a.txt"
  f.writeText("one\ntwo\n")
  println(f.name, f.extension, f.size(), f.readLines())
  (d / "s").mkdirs()
  (d / "s" / "x.log").writeText("hi")
  println(d.glob("**/*.log").map { it.name }, d.walk().map { it.relativeTo(d).path }.toList().sorted())
}
```

```text
a.txt txt 8 [one, two]
[x.log] [., a.txt, s, s/x.log]
```

## Commands

`run { … }` runs commands, pipes and redirections; each `$x` is one argument (a list, one per element). A failing command stops the script.
After the block come modifiers, then one result:

| Method | Meaning |
| --- | --- |
| `.text()`, `.lines()`, `.stream()` | standard output: text (trailing line ends cut), a list, lines as they come |
| `.status()`, `.ok()`, `.result()` | the exit status, a success test (exceptions below), or a map of `stdout`, `stderr`, `status`, `signal`, `stages` |
| `.start()` | a job: `wait()`, `isDone()`, `kill()`; `text()` after `.capture()`; `waitAny(jobs)` |
| `.input(x)`, `.cwd(dir)`, `.env(map)` | standard input, directory, extra environment |
| `.allow(1, 2)`, `.ignore()`, `.timeout(s)` | statuses that are not failures; any status; a `Timeout` (status 124) |

`run { false }.status()` is `1` and `run { false }.ok()` is `false`; neither stops the script.
By default, for `grep`, `egrep`, `fgrep`, `zgrep`, `test`, `[`, `diff` and `cmp`, `.ok()` returns `false` for status 1 and
raises `CommandFailure` for a status above 1. Use `.status() == 0` for a Boolean on every normal exit.

## Times

A time is a number of seconds since 1970 UTC, and a duration a difference of seconds. These are methods on numbers
and strings: write `0.utcText()`, not `utcText(0)`.

| Name | Meaning |
| --- | --- |
| `now()` | the current time, with a fraction |
| `s.toEpoch()`, `s.toEpoch(pattern)` | ISO 8601 text with a zone (`Z`, `+01:00`), or a strftime pattern with `%z` |
| `s.toEpochLocal()`, `s.toEpochLocal(pattern)` | text without a zone, read as local time |
| `t.utcText()`, `t.utcText(pattern)` | ISO 8601 in UTC, or strftime fields |
| `t.localText(…)`, `t.offsetText("+01:00", …)` | the same in the local zone, or at a fixed offset |

The local zone comes from `TZ`. Named zones need the system's tzdata; an unknown `TZ` falls back to UTC, as glibc
does. TOML dates are `DateTime` values with `text`, `offset` and `toEpoch()`.

```kotlin
val t = "2025-06-01T10:15:00Z".toEpoch()
println(t, t.utcText("%Y-%m-%d %H:%M"), t.offsetText("+01:00"), (t + 3600).utcText(), 0.utcText())
```

```text
1748772900 2025-06-01 10:15 2025-06-01T11:15:00+01:00 2025-06-01T11:15:00Z 1970-01-01T00:00:00Z
```

## Documents

| Format | Read | Write |
| --- | --- | --- |
| JSON | `s.parseJson()`, `s.parseJsonLines()`, `f.readJson()` | `x.toJson()`, `x.toJson(indent = 2)`, `xs.toJsonLines()` |
| YAML | `s.parseYaml()`, `s.parseYamlAll()`, `f.readYaml()` | `x.toYaml()`, `xs.toYamlAll()` |
| TOML | `s.parseToml()`, `f.readToml()` | `m.toToml()` |
| INI | `s.parseIni()`, `f.readIni()` | `m.toIni()` |
| XML | `s.parseXml()`, `f.readXml()` | `node.toXml()`, `node.toXml(indent = 2)` |

Documents become maps and lists. XML becomes `XmlNode`s with `name`, `attrs`, `children` and `text`.
Each child must be an `XmlNode` or a string. Both `text` and `toXml()` report an invalid child when they reach it.
`toXml()` requires UTF-8 and rejects control characters forbidden by XML in element text and attribute values.
`toXml(indent = 2)` keeps whitespace in text-only elements such as `<sep> </sep>`. It can replace whitespace
around child elements when there is no other text. Use `xml:space="preserve"` to keep that spacing throughout
a subtree. A nested `xml:space="default"` restores normal indentation.

`parseYaml()` and `parseYamlAll()` take the `leadingZero` option by name. Read fields after parsing, as in
`"port: 80".parseYaml().port`. YAML map keys read as text, even when `toYaml()` wrote a number or Boolean key.
`toYaml()` quotes multiline strings containing tabs. A quote inside a plain value such as `O'Brien` stays part of the value.
In `title: Class of '24  # credit`, the title is `Class of '24` and `yamlSet` preserves `# credit`.
This also holds after literal (`|`) or folded (`>`) block text containing brackets or quotes, including list items
such as `- |-`.

`s.yamlSet(query, v)`, `tomlSet` and `jsonSet` require both the query and the new value. They change one value in
the text and keep the rest, comments included. A replacement string must be UTF-8. These edits and `toXml()`
report the first invalid byte in the string, counting from 1.
`toYaml()`, `toYamlAll()` and `toToml()` also check UTF-8 in the whole serialized document,
including keys and nested values, and report the first invalid byte before returning text.

`sel { … }` is a query: `.a.b`, `.xs[0]`, `.xs[-1]`, `.xs[]`, `..name` (any depth), `.[? it.v > ${n}]`, `.@attr` and
`.text()` for XML. It has `get(doc)` (exactly one match), `getOrNull(doc)`, `findAll(doc)`, `set(doc, v)`,
`update(doc) { … }` and `delete(doc)`. `".a.b".toQuery()` makes one from text.
`set` requires a value, including an explicit `null` to store null. Queries cannot change data class fields or
read-only lists and maps from a table row. Use `r.toMap()` for an editable copy of a row.

```kotlin
val cfg = "servers:\n  - host: a\n    env: prod\n  - host: b\n    env: test\n".parseYaml()
println(sel { .servers[? it.env == "test"].host }.findAll(cfg), sel { ..host }.findAll(cfg))
val x = "<p id=\"1\"><q>hi</q><q>yo</q></p>".parseXml()
println(x.p.attrs, sel { .p.q.text() }.findAll(x))
print("a: 1  # keep\nb: 2\n".yamlSet(".a", 5))
```

```text
[b] [a, b]
[id: 1] [hi, yo]
a: 5  # keep
b: 2
```

## CSV and tables

`s.parseCsv()` gives a list of maps by the header row (cells are text), `s.parseCsvRows()` a list of lists, and
`xs.toCsv()` writes either back; all take `sep = ";"`. A file with only a header row gives `[]`, and `[].toCsv()` is empty text; use `readCsvTable()` to keep the header of an empty table. For typed columns, sorting, joins and SQL over tables, see
the [tour's Tables section](tour.md#tables): `Table.fromCsv`, `Table.fromTsv`, `Table.fromJsonLines`,
`f.readCsvTable()`, `f.csvStream()`, `Table.ls(dir)`, `Table.walk(dir)`, `Table.ps()`.

## Compression

There is no `zstd` object: `zstd.compress(s)` is `s.zstd()`.

- `s.zstd()`, `s.zstd(level = 19)`, `s.gzip()`, `s.gzip(level = 9)`: text or `Bytes` to `Bytes`.
- `b.unzstd()`, `b.gunzip()`; `b.isZstd()`, `b.isGzip()`: decompress `Bytes`; test the magic number.
- `f.zstdTo(dst)`, `f.unzstdTo(dst)`, `f.gzipTo(dst)`, `f.gunzipTo(dst)`: file to file.
- `f.lineSequence("zstd")`, `f.lineSequence("gzip")`: a compressed file's lines.

For example `"hello hello hello".zstd()` prints as `Bytes(size=25)`, and `.unzstd().toText()` gives the text back.

## HTTP

`http.get(url, …)`, `http.post`, `put`, `patch`, `delete`, `head`, `options` and `http.request(method, url, …)` send
the request at once and return a `Response` when the whole body is in. `http.get(url) { r -> … }` streams the body
and closes it when the block ends. `http.client(baseUrl = …, bearer = …)` has the same verbs and shared options.

Options: `query`, `headers` (maps), one body (`body`, `json` or `form`), `contentType`, `accept`, `bearer`,
`basic = [user, password]`, `expectSuccess` (default true), `followRedirects`, `timeout`, `connectTimeout`,
`idleTimeout`, `maxSize`, `maxRedirects`, `retries`, `caFile`, `insecure`, `compressed`.

`maxSize` limits the response body. Responses to HEAD and responses with status 304 have no body, regardless of their `Content-Length`.
`saveTo(file)` replaces a regular file atomically by default. With `overwrite = false` it raises
`IOFailure` with `why = "exists"` if the destination exists, even if created during the download.

A `Response` has `status`, `ok`, `headers`, `url` and the readers `text()`, `json()`, `bytes()`, `lines()`,
`lineSequence()`, `saveTo(file)`. A status of 400 or more throws `HttpFailure` (`why`, `status`, `method`, `url`,
`headers`, `body`) unless `expectSuccess = false`.

```kotlin
val repos = http.get("https://api.example.com/repos", query = [per_page: 100], timeout = 10).json()
val r = http.post("https://api.example.com/items", json = [name: "x"], expectSuccess = false)
http.get("https://example.com/big.tar.zst") { it.saveTo(File("big.tar.zst")) }
```

Only `http://` and `https://` URLs work; another scheme is an error. There are no servers (`http.serve`), no
sockets, no cookies and no multipart bodies.

## Option parsing

`cli(args) { … }` declares the options, one per line, and gives a record of them: `usage "…"`, `about "…"`,
`version "…"`, options (`-j, --jobs N: TYPE = default "help"`, `--[no-]name` for a bool) and positional arguments in
capitals (`FILE`, `SRC...` for several, `NAME?` optional). Types: `int`, `int(a..b)`, `number`, `string`, `file`,
`choice(a|b)`, `count`, `list`, `bool`. `--help`, and with a `version` line `--version`, are built in; a bad argument prints the usage and
exits with status 2. A long name is a camelCase field: `--dry-run` is `o.dryRun`.

```kotlin
val o = cli(args) {
  usage "pack [options] SRC... DEST"
  version "1.0"
  -v, --verbose: count "more output"
  -j, --jobs N: int(1..16) = 4 "parallel jobs"
  -f, --format: choice(tar|zip) = tar "archive format"
  --[no-]color: bool = true "colour output"
  SRC...: file "files to pack"
  DEST "the archive"
}
println(o.verbose, o.jobs, o.format, o.color, o.src, o.dest)
```

With the arguments `-vv -j 8 --no-color a.c b.c out.tar` it prints:

```text
2 8 tar false [a.c, b.c] out.tar
```

In a task script, a top-level `cli(args)` parses options before the first task name. There `--help` prints the options and then the tasks. Inside a task, `cli(args)`
parses the values shared by the tasks, including `name=value` words that name no task and everything after
the first `--`. For example, with `build -- main.c` it receives just `main.c`. The script's `args` still holds
the full list. A separate list passed to `cli` is parsed as supplied inside a task.

## Async

- `async { … }` starts a task and gives a `Deferred`: `await()`, `isDone()`, `cancel()`, `isCancelled()`.
- `awaitAll(a, b, …)` or `ds.awaitAll()`: all values, in order.
- `xs.mapAsync(limit = n) { … }`: `map` with up to `n` tasks at once.
- `scope(limit = n) { … }`: at most `n` of its tasks run at once, and it waits for all of them.
- `withTimeout(s) { … }`: throws `Timeout` after `s` seconds. `sleep(s)` pauses: `sleep(0.25)` is 250 ms.

Tasks take turns in one thread: a task runs until it waits (a command, a request, `sleep`).

## Environment and process

- `env["NAME"]`, `env.NAME`, `env["NAME"] = "v"`, `"NAME" in env`, `env.remove("NAME")`, `env.toMap()`; commands see
  changes.
- `args`: the script's arguments, a list of strings.
- `script.file`, `script.dir`, `script.name`, `script.pid`, `script.ppid` (`file` is null for `-c`).
- `stdin.readLine()` returns the next line or null at EOF. After `break` in `for (line in stdin)`, a
  `run { … }` command inheriting a seekable input gets the remaining bytes. A loop over a pipe can buffer
  bytes for later script reads. Use `stdin.readLine()` to read a header before passing a pipe to a command.
  `stdin.text()` reads the rest and `stdin.isTty()` tests for a terminal.
- `exit(n)` ends the script; `onExit { … }` runs at its end, also after a signal it can catch, within a cleanup budget of five seconds.

## Blocks

- `run { }`: commands, pipes and redirections (see Commands).
- `sh { }`, `sh(a, b) { }`: POSIX sh with `set -e -o pipefail`; values arrive as `$1`, `$2`, or by name: `sh(x = v) { }`.
- `sql { }`, `sql(db) { }`: SQLite, in memory by default; `sqlite.open(path)`, `sqlite.memory()`; `.one()`, `.scalar()`.
  If two columns share a name, you can still check `rows.size`, but reading or exporting a row raises an error.
  Give the columns distinct names with `AS`, as in `select a.id as a_id, b.id as b_id from a, b`.
  `attach` and `vacuum into` are refused, because they open files on their own (`vacuum into ''` writes a copy in
  memory and drops it). `vacuum` works; it needs about as much memory as the database is large. A database in WAL mode
  is opened alone: while another program or connection has it open, the query fails with `database is locked`, and
  others wait until you close yours. It cannot be opened with the mode `"r"`.
  See [SQLite callbacks and backup](#sqlite-callbacks-and-backup).
- `re { }`: a PCRE2 regex value (there is no `regex { }`).
- `json { }`: a JSON literal, checked when the script compiles.
- `jq { }`, `jq(x) { }`: a jq filter; gives the list of its outputs.
- `awk { }`: an awk program; takes the same methods as `run { }`.
- `make { }`: Makefile rules, added to the script's tasks.
- `cli(args) { }`: the option parser. `sel { }`: a document query (see Documents).

### SQLite callbacks and backup

Register callbacks on the connection you pass to `sql(db)`. A scalar function runs once per call.
An aggregate starts each group at the initial value (here `0`). A window function also takes an
inverse step to remove rows as the frame moves. A collation compares two strings.

```dsh
val db = sqlite.memory()
sql(db) { create table items(name text, n integer) }
sql(db) { insert into items values ('a', 1), ('b', 2), ('c', 3) }

db.function("twice", 1, true) { x -> x * 2 }
db.aggregate("add_all", 1, 0) { sum, x -> sum + x }
db.window("rolling", 1, 0, { sum, x -> sum + x }, { sum, x -> sum - x })
db.collation("rev") { a, b -> b.compareTo(a) }

println(sql(db) { select twice(add_all(n)) from items }.scalar())  // 12
println(sql(db) {
    select rolling(n) over (order by name collate rev rows 1 preceding) as total
    from items order by name collate rev
}.map { it.total })  // [3, 5, 3]
```

On the same connection, refuse deletes when SQLite prepares a statement, interrupt a long query
when the progress callback returns `true`, and print each statement as it starts. Trace output
includes bound values. The last block copies the database to a second connection one page at a
time, replacing the target's contents.

```dsh
db.authorizer { action, a, b, database, trigger -> action != "delete" }
var checks = 0
db.progress(1000) { checks += 1; checks >= 100 }
db.trace { statement -> println(statement) }
println(sql(db) { select count(*) from items }.scalar())
db.progress(0)
db.trace(null)
sqlite.memory().use { target ->
    db.backup(target, 1) { remaining, total -> println("$remaining of $total pages left") }
}
db.close()
```

Use a second connection for SQL inside a callback. A callback cannot use or close its own
connection. The built-in authorizer runs first, so your authorizer can only restrict access further.
If a collation throws, the statement changes nothing, and an open transaction stays as it was before the statement.
In a transaction, a long statement first runs to its end.

On a connection with a collation, a statement with `returning` that is read only in part does not wait: before the next
statement that writes, the rows it has left are read into memory. Outside a transaction it also commits then.

A signal that interrupts a statement in a transaction undoes the whole transaction. The rest of it cannot be committed
by mistake: every statement that writes, and `commit`, is an error until `rollback`. Statements that read still work.
