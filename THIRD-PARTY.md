# Third-party code and notices

`LICENSE` covers dialectsh's original work. It does not relicense
vendored code or borrowed tests.
Code originally written for Appubox, the author's earlier unpublished project,
is dialectsh's own code under `LICENSE` (see "Appubox-derived code").
The licence texts of the bundled libraries are collected in
`THIRD-PARTY-NOTICES.md`.

## Libraries compiled by `proto/build.sh`

Versions and licence choices below come from the vendored `UPSTREAM` files and
licence texts. Paths are relative to the top of the tree; some projects keep the
licence in a source or HTML file.

| Library | Version | Upstream | SPDX licence used | Vendored licence text |
| --- | --- | --- | --- | --- |
| Lua | 5.4.9 | https://www.lua.org/ | MIT | `third_party/lua-5.4.9/doc/readme.html` (License section) |
| toybox | 0.8.15, locally patched | https://github.com/landley/toybox | 0BSD | `third_party/toybox/LICENSE` |
| One True Awk | 20261106, upstream `72e9b56c`, local patches | https://github.com/onetrueawk/awk | LicenseRef-AWK-Lucent | `third_party/onetrue-awk/LICENSE` |
| PCRE2 | 10.45 | https://github.com/PCRE2Project/pcre2 | BSD-3-Clause WITH PCRE2-exception | `third_party/pcre2-10.45/LICENCE.md` |
| zlib | 1.3.1 | https://zlib.net/ | Zlib | `third_party/zlib-1.3.1/LICENSE` |
| Zstandard, including its bundled xxHash | 1.5.7 | https://github.com/facebook/zstd | BSD-3-Clause | `third_party/zstd-1.5.7/LICENSE`; xxHash's choice is stated in `lib/common/xxhash.h` in that directory |
| bzip2 (libbzip2), for Python's `bz2` | 1.0.8, unmodified | https://sourceware.org/bzip2/ | bzip2-1.0.6 | `third_party/bzip2-1.0.8/LICENSE` |
| SQLite | 3.54.1 | https://www.sqlite.org/2026/sqlite-amalgamation-3540100.zip | blessing (public-domain dedication) | `third_party/sqlite-3.54.1/sqlite3.c` (opening `sqliteInt.h` notice); also `sqlite3.h` |
| Mbed TLS | 3.6.8 LTS | https://github.com/Mbed-TLS/mbedtls | Apache-2.0 (dual-licensed Apache-2.0 OR GPL-2.0-or-later upstream) | `third_party/mbedtls-3.6.8/LICENSE` (Apache option) |
| CORE-MATH, 13 binary64 functions (exp, log, log2, log10, sin, cos, tan, asin, acos, atan, atan2, pow, cbrt) | upstream commit `a7efb970`, unmodified | https://core-math.gitlabpages.inria.fr/ | MIT | `third_party/core-math/LICENSE`; each source file repeats the notice with its authors' copyright (`third_party/core-math/ORIGIN.toml` lists the files) |
| FreeBSD libc regex (Henry Spencer's), locally patched | FreeBSD `031e7116` | https://github.com/freebsd/freebsd-src (`lib/libc/regex`) | BSD-3-Clause AND Spencer-94 | `third_party/freebsd-regex/COPYRIGHT`; the BSD-3-Clause text in the file headers, e.g. `third_party/freebsd-regex/regcomp.c` |
| libcurl | 8.23.0 | https://curl.se/ | curl AND ISC | `third_party/curl-8.23.0/COPYING`; ISC texts in `lib/curlx/inet_ntop.c` and `lib/curlx/inet_pton.c` in that directory |

The FreeBSD regex is dialectsh's one regex engine (toybox's grep, sed, find
-regex, expr and the other applets, and bash's `=~`), the same on every C
library; its changes are listed in `third_party/freebsd-regex/UPSTREAM` and
marked `dialectsh:` in the code, as the Spencer-94 notice asks. That notice's
1994 Berkeley text in `COPYRIGHT` still has the advertising clause, which the
University of California rescinded in 1999; the file headers carry the
3-clause text.

Local toybox changes include the copy and link checks in `toys/posix/cp.c`
and `toys/posix/ln.c`. See `third_party/toybox/UPSTREAM` for details.

`LicenseRef-AWK-Lucent` names the permissive Lucent Technologies 1997 notice
in the referenced file, including its advertising restriction. It is not the
Lucent Public License (`LPL-1.0` or `LPL-1.02`).

One True Awk's generated `awkgram.tab.c` and `awkgram.tab.h` also contain the
GNU Bison 3.8.2 skeleton notice: `GPL-3.0-or-later WITH Bison-exception-2.2`.
The exception permits distribution of the containing work under chosen terms;
retain the notices in `third_party/onetrue-awk/awkgram.tab.c` and `.h`.

SQLite and libcurl are optional (`DSH_SQLITE=0`, `DSH_HTTP=0`). With HTTP off,
Mbed TLS hashes remain compiled. With `DSH_ZSTD=0`, Zstandard's xxHash remains.
The BSD option is used for Zstandard, and the Apache option for Mbed TLS.
Mbed TLS's `LICENSE` in this tree therefore carries only the Apache-2.0 text,
with upstream's statement of the dual licence.
The stage-0 build helper also uses Zstandard's dictionary builder; its bundled
libdivsufsort-lite has an MIT notice in
`third_party/zstd-1.5.7/lib/dictBuilder/divsufsort.c`. That builder is not linked
into dialectsh.

The normal build dynamically links the system C/math/thread libraries; these
are not vendored here. Binary release packaging must carry applicable notices
and licence texts from the table, including the Mbed TLS Apache-2.0 text.

## brush-parser grammar port

`proto/lib/bash/parse.lua` ports brush-parser's grammar (`peg.rs`, `word.rs`)
to Lua recursive descent. Upstream: https://github.com/reubeno/brush.
The port's source revision is not recorded. brush is under the following MIT
notice:

> MIT License
>
> Copyright (c) 2024 reuben olinsky
>
> Permission is hereby granted, free of charge, to any person obtaining a copy
> of this software and associated documentation files (the "Software"), to deal
> in the Software without restriction, including without limitation the rights
> to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
> copies of the Software, and to permit persons to whom the Software is
> furnished to do so, subject to the following conditions:
>
> The above copyright notice and this permission notice shall be included in all
> copies or substantial portions of the Software.
>
> THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
> IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
> FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
> AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
> LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
> OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
> SOFTWARE.

## jq prelude, parser and help lineage

The `PRELUDE` in `proto/lib/rt/jq.lua` is taken or adapted from jq 1.8.2's
`src/builtin.jq`, some builtins in `proto/lib/rt/jq_builtins.lua` follow its definitions, and
the JSON text parser in `proto/lib/rt/jq_json.lua` is a Lua port of jq 1.7.1's
`src/jv_parse.c`; upstream https://github.com/jqlang/jq. The `--help` text and usage-error tail in
`proto/lib/cmd/jq.lua` are adapted from jq's help. These are covered by jq's MIT
notice in `licenses/jq.txt`, also reproduced below.

> jq is copyright (C) 2012 Stephen Dolan
>
> Permission is hereby granted, free of charge, to any person obtaining
> a copy of this software and associated documentation files (the
> "Software"), to deal in the Software without restriction, including
> without limitation the rights to use, copy, modify, merge, publish,
> distribute, sublicense, and/or sell copies of the Software, and to
> permit persons to whom the Software is furnished to do so, subject to
> the following conditions:
>
> The above copyright notice and this permission notice shall be
> included in all copies or substantial portions of the Software.
>
> THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND,
> EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF
> MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND
> NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE
> LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION
> OF CONTRACT, TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION
> WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.

## Data and text taken from other projects

The licence texts named here are in `licenses/`, and also in
`THIRD-PARTY-NOTICES.md` in a release tree.

| Files | Taken from | Licence | Text |
| --- | --- | --- | --- |
| `proto/lib/nu/helpdata.lua`, `proto/lib/nu/sigdata.lua` | Command descriptions, examples and signatures from `scope commands` of Nushell 0.117.0 (https://www.nushell.sh/) | MIT | `licenses/nushell.txt` |
| `proto/lib/nu/nustd.lua` | Constants of the standard library module `std/math` (`std/math/mod.nu`) of Nushell 0.117.0 (https://www.nushell.sh/); the notice is in the file | MIT | `licenses/nushell.txt` |
| `proto/t/table/nu-expected.txt` | Output and error messages recorded from Nushell 0.117.0 | MIT | `licenses/nushell.txt` |
| `proto/lib/cmd/_rgtypes.lua` | The file-type list of ripgrep 15.2.0 (`rg --type-list`, https://github.com/BurntSushi/ripgrep), dual-licensed Unlicense OR MIT; used here under MIT | MIT | `licenses/ripgrep.txt` |
| `proto/lib/rt/ninja.lua` (the `.ninja_log` command hash) | rapidhash as vendored by ninja 1.13.2 (`src/third_party/rapidhash/rapidhash.h`, https://github.com/Nicoshev/rapidhash), reimplemented in Lua with its seed and secrets; rapidhash is based on wyhash by Wang Yi | BSD-2-Clause | `licenses/rapidhash.txt` |
| `proto/lib/pure/ucase.lua`, `proto/lib/pure/width.lua` | Case mappings (Unicode 15.1.0) and display widths from the Unicode Character Database | Unicode-3.0 | `licenses/Unicode-3.0.txt` |
| `proto/lib/bash/parse.lua`, `proto/lib/bash/brace.lua` | brush-parser grammar, see above | MIT | `licenses/brush-parser.txt` |
| `proto/lib/rt/jq.lua` (`PRELUDE`), `proto/lib/rt/jq_builtins.lua` | jq's `src/builtin.jq`, see above | MIT | `licenses/jq.txt` |
| `proto/lib/rt/jq_json.lua` (the JSON parser) | A Lua port of jq 1.7.1's `src/jv_parse.c` state machine, see above | MIT | `licenses/jq.txt` |
| `proto/lib/cmd/jq.lua` (`--help` text and usage-error tail) | Adapted from jq's command-line help | MIT | `licenses/jq.txt` |
| `proto/lib/clitools/clilib.quote.lua` | Unicode 16.0.0 range data from the Unicode Character Database | Unicode-3.0 | `licenses/Unicode-3.0.txt` |
| `proto/lib/rt/python/unicode_data.lua`, `proto/lib/rt/python/normalization.lua`, `proto/lib/rt/python/ucd_extra.lua`, `proto/lib/rt/python/ucd_legacy.lua`, `proto/lib/rt/python/ucd_aliases.lua`, `proto/lib/python/identifier_data.lua`, `proto/lib/python/unicode_names.lua` (generated by `proto/t/python/gen_*.py`) | Character properties, case and normalisation data, identifier ranges, character names and their aliases of the Unicode Character Database 15.1.0 (in `ucd_legacy.lua`: 3.2.0), read through CPython 3.13's `unicodedata` | Unicode-3.0 | `licenses/Unicode-3.0.txt` |
| `proto/core/translit.h` (generated; its generator is not published) | The transliteration table of iconv `//TRANSLIT` and `s.toAscii()`: decompositions and categories from the Unicode Character Database 17.0.0, and ASCII texts from anyascii 0.3.3 (https://github.com/anyascii/anyascii) for Latin, Greek, Cyrillic, punctuation and symbols | Unicode-3.0 AND ISC | `licenses/Unicode-3.0.txt`, `licenses/anyascii.txt` |

## Appubox-derived code

Jan Kotek, dialectsh's author, is the sole author of Appubox, an unpublished
project made mostly of Lua command-line tools. Code he first wrote for Appubox
is part of dialectsh under the top `LICENSE` (MIT), with no separate notice:
`proto/lib/clitools` (gzip and its companion scripts, join, numfmt, file and
their helpers), the just and jq frontends (`proto/lib/fe_just.lua`,
`proto/lib/rt/just.lua`, `proto/lib/rt/jq.lua`, `proto/lib/cmd/jq.lua`),
`proto/core/mod_gz.c` and the jq and just test cases. The third-party
content in these files is listed above: the Unicode data in `clilib.quote.lua`,
and in `proto/lib/rt/jq.lua` the `PRELUDE` from jq's `src/builtin.jq` and the
JSON parser ported from jq's `src/jv_parse.c`, plus the help text in
`proto/lib/cmd/jq.lua`, all under jq's MIT notice.

# Third-party notices

| Source | License | Use |
| --- | --- | --- |
| Appubox contributors, `appu_exec.c` and `appu_exec.h` | 0BSD | Script execution rules adapted in [noexec.lua](proto/lib/rt/noexec.lua), which includes the original notice |
