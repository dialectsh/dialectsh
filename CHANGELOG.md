# Changelog

## Versions and tags

Releases are tagged `vMAJOR.MINOR.PATCH`; the first one is `v0.1.0`. `dialectsh --version` prints the whole version
(`dialectsh 0.1.1`; 0.1.0 itself printed the short form, `dialectsh 0.1`).

Before 1.0 there is no compatibility promise between minor versions: 0.2 will change names, interfaces and the
script language. In this repository 0.2 will land as a new commit on top of 0.1. History is never rewritten and
never force-pushed, so the `v0.1.0` tag and every commit under it stay as they are, and existing clones can pull.

## Unreleased

Changes on `main` since 0.1.1, not yet tagged:

- Python (experimental): about 4.3 times CPython's time across `t/python/bench`, was 4.8; error output matches
  CPython in 46 of 47 diagnostic fixtures; the REPL uses the shell's line editor (history, Ctrl-R, completion);
  CJK codecs (Shift JIS, GBK, GB18030, Big5, EUC-KR and others), loaded on first use; many standard library fixes
  found with CPython's `Lib/test`.
- Compatibility suites: jq 629 of 629; GNU make's own tests 113 of 136 (was 72); busybox ash 326 of 357 (was
  279); bash's own tests 61 of 83 (was 47); zsh's test files 900 of 2110 (was 779); gawk programs 375 of 608 (was
  279); POSIX utilities 1836 of 2213 (was 1773); tar archives from libarchive 64 of 70 and from Go 36 of 43;
  toybox 73 of 122.
- `make -j` echoes each recipe line before it runs; zsh rejects invalid `Z` flags; `cp` and `mv` messages keep
  the whole file name.
- `install.sh` makes the `dialectsh-NAME` links; a copied development build explains where its library is.
- The build no longer fails on binary size; it reports the native code and embedded library sizes.

## 0.1.1 - 2026-12-20

- **Applets closer to GNU.** A differential run of the bundled utilities against GNU coreutils, findutils, grep and
  sed (about 1,300 cases) fixed these. `cat -n`, `-b` and `-s`, `xargs -L N` (`-l`, `--max-lines`) and
  `du --max-depth=N` no longer run the host's program, or fail where there is none. `env echo --`, `xargs echo --`
  and other calls that reach the `echo` utility print the `--`, as GNU echo. `tr` with one string and no `-d` or
  `-s` is an error (status 1), not a copy of its input. `ln -v` reports on standard output. `nl` ends a last line
  that has no newline with one. `date -d` and `touch -d` read `01/02/2020` and `01/02/20` month first, as GNU date
  (the first was refused, the second gave the year 1).
- **The Python frontend ships, experimental.** `dialectsh-python` (or `dialectsh --dialect python`) runs a subset of
  Python 3.13 on the shared runtime, with a standard library written in Lua for dialectsh; it was development-only
  before. A release build embeds it, and a script loads only the modules it imports: `dialectsh -c` without Python
  reads no Python file. Threads and asyncio are provisional, it is slower than CPython, and C extensions do not
  load (`orjson`, `ujson`, `psutil` and `charset_normalizer` have replacements of our own). It is refused under
  `--untrusted`, and no `python` compatibility name is made. See [docs/frontends/python.md](docs/frontends/python.md).
  `t/check.sh` runs its smoke and syntax suites, and CI also compares it with CPython 3.13.
- **Python at the prompt.** With no script, command or module, `dialectsh-python` prompts with `>>>` on a
  terminal and `...` for a continuation line. Use `-i` to get the prompt on a pipe too.
- **Python generator cleanup.** When a `for` loop calls a generator function or method directly, leaving
  the loop early closes the generator and runs its `finally` blocks before the next statement. A loop over
  a saved iterator leaves it open. At shutdown, suspended generators close in reverse order of creation.
- **Python libraries.** `codecs` provides incremental encoders and decoders, stream readers and writers,
  and transcoding streams. An installed `charset_normalizer` 3.5.3 now imports and runs its Python code.
  Tests from CPython's `Lib/test` drive fixes in `xml.etree`, `pickle`, `email`, `configparser`, `csv`, `json`,
  `decimal`, `datetime` and `statistics`.
- **Sockets.** The core has server sockets (TCP over IPv4 and IPv6 and Unix stream: bind, listen, accept, socket
  options, shutdown) and datagram sockets (UDP over IPv4 and IPv6 and Unix datagram: send, receive, sendto,
  recvfrom). They are refused under `--untrusted` and under a policy. The Python frontend uses them for `socket`,
  `socketserver` (UDPServer too), `http.server` and logging's network handlers; a blocked socket wait or `sleep`
  is interrupted by Ctrl-C.
- **SQLite callbacks.** A database can call back into the script: functions, aggregates and window functions,
  collations, an authorizer, a progress handler and a trace, and online backup to another database, in dialectsh
  script and in Python's `sqlite3` (`create_function`, `create_aggregate`, `create_window_function`,
  `create_collation`, `set_authorizer`, `set_progress_handler`, `set_trace_callback`, `backup`). A callback cannot
  use its own connection while it runs. SQLite also refuses a callback's attempt to close the cursor
  fetching the current row, which could free memory still in use.
  Under `--untrusted` the built-in authorizer still decides first.
  See [SQLite callbacks and backup](docs/library.md#sqlite-callbacks-and-backup).
- **Extended glob patterns** (`*(a)`, `!(x)`, `@(a|b)`) match in one pass
  without exponential backtracking or stack overflow on a million characters. A pattern past the nesting
  or work limit gives an error with status 2.
- **Deep directory trees.** `rm -r`, `du`, `find`, `chmod -R`, `cp -r` and `ls -R` work at a depth of 10,000 and
  past `PATH_MAX`, holding at most 16 directory descriptors; a directory moved during the walk stops it with
  status 1. `find -L` through deeply nested links no longer crashes. `cp` retries entries that hit the descriptor
  limit.
- **Crashes.** A crash in C code (SIGSEGV, SIGBUS, SIGFPE, SIGILL, SIGABRT) prints the builtin or applet and the
  strand it happened in before the shell exits.
- **Stopping jobs.** A process strand that receives a termination signal passes it to its children and
  kills any still running after two seconds. A hang-up leaves the children running.
- **Diagnostics.** dialectsh script errors show `FILE:LINE:COLUMN` and the source line with a caret under
  the error. Syntax errors say "expected X, found Y". Ten diagnostic codes include a suggested fix.
- **Interactive.** `cd` completes and highlights directories, completion handles directory names with blanks, `$HO<Tab>`
  offers environment names, a paste of several commands runs them all, sh and bash complete quoted paths, job
  notices name the job (`[1] PID`, Stopped, Done, Exit), and `$-` contains `m`.
  At the sh and dialectsh prompts, the `history` builtin and `fc -l` list previous commands. Finished jobs
  leave the `jobs` list. The completion menu shows matches in columns and pages through long lists. The
  editor redraws input that takes up more rows than the terminal has.
- **File utilities.** `cp -v`, `mv -v` and `rm -v` report their work in GNU's format. For a missing file
  `X`, `chmod`, `chown` and `chgrp` report `cannot access 'X'`.
- **Command-line errors.** Errors raised with a value other than a string no longer print `main: (null)`.
  When `--help` or `--version` writes to a closed pipe, dialectsh exits quietly with status 141.
- **zsh.** Fifteen fixes for installed zsh functions cover `<a-b>` numeric patterns, `1+=value`, `#`
  in patterns, multi-word patterns `(x *)`, `case ($x)`, the order of redirections for assignment errors, `(z)`
  splitting and the `:s` glob qualifier.
- **bash.** `help` lists the options of `hash`, `pushd`, `popd` and `dirs`; `LINENO` is right inside multi-line
  command substitutions.
- **Robustness from fuzzing.** Brace expansion stops at 100,000 words; an empty jq program under `--check`, `!!`
  after a multi-command `run` block, a zsh command name with a NUL and `strftime`'s `%N` no longer fail internally.
- **Debian and root.** `ulimit -Sn unlimited` as root fails with EINVAL as in bash, and `exec` of a directory
  names its full path.
- **Faster under a policy.** The policy check on opening a file costs about 1.1 ms, down from 4.1 ms (`ps` under a
  policy is 3.5 times faster).
- **Memory.** Function bodies compiled by `eval` are cached up to 512 per state instead of piling up.
- **Builds.** Release builds are reproducible: the same commit and toolchain give a byte-identical binary in any
  directory (glibc, Alpine, clang); `sh t/repro.sh` checks it. The build works with Alpine 3.25's fortify-headers 3.
  README gains clone and install steps and rows for Fedora 45, Alpine 3.25 and Arch Linux.
- **Tests.** `t/check.sh` runs 25 suites. They cover every frontend through every entry point, trusted
  and untrusted, as well as crash reports, sockets, bash job control and Python smoke and syntax tests.
- **awk's output pipes.** `print | "command"` to a command that has already exited (`true`, `head -1` after its
  line) no longer kills awk with `SIGPIPE` (status 141; in a dialectsh script the whole script stopped). It is a
  write error, as in gawk: awk reports `write error on command` and exits 2. Writing to awk's standard output after
  the reader has gone still ends it with `SIGPIPE`.
- **Fewer hand-overs to the host's programs.** These no longer run the host's program of the same name (they
  failed where none is installed, as on Alpine): `cat -A`, `-E`, `-T` and their long forms, with GNU's output byte
  for byte (M- and ^ notation, `^M$` for a CR before a newline); `cat -e` and `-t` now also show nonprinting
  characters, as GNU's and BSD's do (`-vE`, `-vT`). `grep --label=NAME` names standard input, and under `-P` a bad
  `-A`, `-B`, `-C` or `-m` value is GNU's message and status 2. `date` refuses an option GNU date lacks too, such
  as toybox's `-D`, with GNU's message and status 1. In bash mode the `ps` front takes `--ppid LIST`,
  the `pgid` and `stat` columns and `-o pid=,comm=` (one empty header each, as procps 4). `grep -r PATTERN -`
  exits 0 on a match (it was 2). The fallback allowlist is down from 12 entries to 5.
- **Defaults and null.** A parameter's default now applies only when the argument is left out, as in Kotlin and
  Python. An explicit `null` is passed: for `fun f(t: Int? = 30) = t`, `f(null)` gives null, where it gave 30, and
  `f(1, null, 9)` passes null for the middle parameter. Leaving out trailing arguments and skipping by name
  (`f(1, c = 9)`) still select the defaults, and a default is no longer evaluated for a given null. `P(null)` now
  agrees with `p.copy(x = null)`. The same holds when a library method calls the function: `[null].map(f)` passes
  null where it gave the default. A parameter with a non-null type and a default (`t: Int = 30`) refuses a null: a
  load-time error (D33) for a literal `null`, else a run-time error with the same text. **Quiet change:** a
  forwarder such as `fun h(y = null) = f(y)` now gives `f` a null instead of selecting `f`'s default, with no
  message; write `f(y ?: "d")`, or give `f` a `null` default and write `x ?: "d"` inside it. Options of library and
  prelude functions keep treating null as absent (`joinToString(separator = null)`). See
  [functions](docs/tour.md#functions).
- **Transliteration.** iconv `//TRANSLIT` uses one built-in table in every locale and on every C library, musl
  and static builds included (musl had no `//TRANSLIT`): `café` gives `cafe` under `LC_ALL=C` too (glibc: `caf?`),
  accents go as Python's NFKD idiom drops them, `ä` is never `ae`, `ß` is `ss`, `€` `EUR`, `½` `1/2` (after a digit with a blank, `1½` `1 1/2`, never the number `11/2`), `≠` `!=`, `①`
  `(1)`, `™` `(TM)`, Greek and Cyrillic are romanized, and a character with no ASCII form (CJK, emoji) gives `?` with
  status 0. New in dialectsh script: `s.toAscii()` with the same table, and `s.toAscii("")` drops what has no ASCII
  form. The table is generated from Unicode 17.0.0 and anyascii 0.3.3 (ISC); a build with `DSH_LOCALE=0` keeps only a
  small fallback (accents of U+00C0 to U+017F and combining marks).
- **SIGPIPE.** When `SIGPIPE` was ignored as the shell started (systemd's default, Python's `os.system`,
  `env --ignore-signal=PIPE`), `echo`, `printf` and other builtins of the top-level shell that write to a closed
  pipe fail with `write error: Broken pipe` and status 1, and the script goes on, as in bash. The shell died with
  status 141, printed nothing and skipped the rest of the script after its `EXIT` trap. At the prompt, `trap - PIPE`
  keeps such an inherited ignore, as bash does for the programs it starts (interactive bash itself dies on its own
  write); it reset `PIPE` to its default. See
  [sh](docs/frontends/sh.md).
- **date -R and --rfc-3339.** The bundled `date` has `-R` (`--rfc-email`, `Fri, 18 Dec 2026 21:04:05 +0100`) and
  `--rfc-3339=date|seconds|ns` (`2026-12-18 21:04:05+01:00`), and `-I` takes GNU's names (`-Ihours`,
  `--iso-8601=ns`, or a prefix), always with English names and byte for byte as GNU date, with `-u`, `-d`, `-r` and
  `TZ`. They used to run the host's `date`, and failed where there is none (Alpine, minimal containers). The last
  of `-I`, `-R` and `--rfc-3339` wins; one of them with `+FORMAT`, or a bad or ambiguous argument, is GNU's error
  and status 1. A year before 1000 keeps GNU's four digits in these, `%Y`, `%C` and `%F` (`0001-01-01`).
- **date sets the clock only when asked, as GNU date.** The operand that sets the clock is `MMDDhhmm[[CC]YY][.ss]`
  only; with `-d` or `-r` an operand must be a `+FORMAT`, and `-s` with them is refused, with GNU's messages and
  status 1. Run with the privilege to set the clock, `date -I hours` (for `-Ihours`), `date tomorrow` or
  `date -d @0 hours` set it an hour or a day ahead, where GNU date refuses them.
- **Dates follow LC_TIME.** On glibc, `date` (month and day names, `%c %x %X %r %p`, and the default format from the
  locale, as GNU date), the month names of `ls -l` (padded to one width, as GNU ls: on the left for a name that starts with a digit, ` 3月`) and awk's `strftime()` follow
  `LC_TIME` (or `LC_ALL`, else `LANG`), as GNU date, GNU ls, gawk and dialectsh's own `printf %()T` and `sort -M` do.
  They printed English in every locale. `C`, `POSIX` and a locale that is not installed still give English names,
  and parsing (`date -d`, `touch -d`) and `date -I` stay locale-free. musl and Bionic builds keep
  English names. awk's `strftime()` without arguments now uses gawk's format, `%a %b %e %H:%M:%S %Z %Y` (it was
  `%c`, without the zone).
- **Command line.** `--version` and `DIALECTSH_VERSION` give the whole version, `0.1.1`, not `0.1`. An unknown long
  option (`dialectsh --nonsense`) is refused as `--nonsense: invalid option` with the usage, status 2, as bash does;
  it was read as a string of short options (`set: Illegal option -d`). An option refused before `--version` or
  `--help` fails the start with status 2 (`dialectsh -Z --version`), as bash does. `--version` and `--help` after
  `--dialect NAME` answer for NAME under the old name `dsh` too. `--untrusted` before `--dialect NAME` selects the
  frontend as a leading `--dialect` does (`dialectsh --untrusted --dialect just --list` was refused as an unknown
  option; just now refuses to run untrusted). `-c --dialect=NAME` is read as `-c --dialect NAME`.
- **Numbers.** A Rational is now always a numerator and a denominator of 64 bits each (the packed small form, left
  in 0.1.0 by accident, is gone). Int widens from 63 to 64 bits (−2^63 to 2^63 − 1): results between 2^62 and 2^63
  that raised an overflow now succeed, and JSON, YAML, TOML, SQL and command-line integers in that range are read.
  Overflow is still an error, never a wrap or a Double; −2^63 has no fraction form, so an exact result that needs
  it as a numerator raises an overflow. Fraction-heavy arithmetic is somewhat slower.
- **Grouping and commands in lambdas.** Parentheses no longer decide whether a command block is a statement or a
  value. `(run { … })` as a statement, or as the last line of a lambda, captured the output and dropped it without a
  word (`[1].map { (run { echo hi }) }` gave `[hi]`, `(run { echo hi })` alone printed nothing); both are now
  load-time errors (D29) that name `run { … }.text()`. A `try` whose bodies all end in a command, and `let` whose
  value is used (`val v = x.let { run { … } }`), at the end of a lambda are D29 as `map { run { … } }` already was;
  `x?.let { run { … } }` as a statement and `also` are unchanged. A lambda kept in a value that ends in a command
  (`val f = { run { … } }; xs.map(f)`) gave `[null]` after running the command; `map`, `filter` and the other
  methods that use the value now refuse it before the first call, and a declared type `() -> String` refuses it
  when it is assigned. The load-time and the run-time check read one list of those methods, which now has
  `joinToString`, `associate`, `distinctBy`, the comparators `sortWith` and `sortedWith`, and a regex `replace`
  with a function; `let` and `ifEmpty` refuse it where their own value is used, also when a lambda kept in a value
  ends in `it.let(f)` with such an `f`. `(if …)`, `(when …)` and `(try …)` alone on a line are the statement, so their
  commands run (the output was captured and dropped), and a command block as a condition is D29 in parentheses
  and in an `if` used as a value too. See [commands](docs/tour.md#commands).
- **Text and numbers.** In dialectsh script, text that reads as a number `+` a number is an error for a string
  literal too: `"10" + 5` gave `105` and is now the error that `val s = "10"; s + 5` already was. Text whose number
  is too large or small to keep exactly now counts as a number: `"1e20" + 1` gave `1e201` and `"1e-400" == 0` was
  false; both are errors that name `s.toDouble()`. Whether text reads as a number is decided in time linear in its
  length. See [text is not a number](docs/tour.md#text-is-not-a-number).
- **Platforms.** dialectsh builds and passes its checks with musl libc (Alpine 3.21 and 3.22, gcc and clang);
  `./build.sh -static` there gives a static binary that also runs on glibc systems. The static binary resolves host
  names with musl's resolver (`/etc/hosts` and `/etc/resolv.conf`), not the system's NSS modules, so names known only
  to systemd-resolved's `nss-resolve`, mDNS, LDAP or NIS do not resolve. What else differs on musl is listed under
  [supported platforms](docs/architecture.md#supported-platforms).
- **Android (Bionic):** dialectsh compiles and links with the Android NDK for x86_64 and aarch64 at API level 30
  (PIE and static); it has not been run on Android. CI checks that it builds (compile only). See
  [supported platforms](docs/architecture.md#supported-platforms).
- **Maths.** `exp`, `ln`/`log`, `log2`, `log10`, `sin`, `cos`, `tan`, `asin`, `acos`, `atan`, `atan2`, `cbrt` and
  `pow` (with a Double) are now correctly rounded (CORE-MATH, MIT) in dialectsh script's `math.*`, `ln` and `pow`, in
  Lua's `math` and `^` in every frontend, and in awk's `exp`, `log`, `sin`, `cos`, `atan2` and `^` (but for a whole
  exponent of 0 or more, which awk multiplies out), so they print the same digits on every C library: musl's results
  had differed from glibc's in up to 18% of `atan2` results. `math.sqrt` is exact as before; `math.hypot` keeps its
  own formula and is not correctly rounded (`math.hypot(1, 5)` is 5.099019513592785, one unit above √26). This is a
  one-off change on glibc too: about 0.1% of results differ in the last digit from earlier glibc output, `log10` about
  1.7%. `math.cbrt` was `pow(x, 1/3)` with a fix-up and now differs in the last digit for most inputs (exact cubes
  stay whole). A NaN made by an invalid operation (`sin` of infinity, `asin(2)`, `log` of a negative number) may
  change sign, now the same on every C library. awk's `2 ^ -1074` and other exact results below the normal range now
  print the number instead of "pow result out of range"; an inexact one still reports it. jq's maths is unchanged: jq
  follows the C library, as jq does. A build whose compiler lacks `__int128` (tcc) keeps the C library's maths and
  says so.
- **Fixed:** on a C library without `REG_STARTEND` (musl), `grep -o`, `grep -w` and a second match on a line no
  longer loop forever.
- **CI** also builds and checks in containers: Alpine 3.22 (musl; development, release and static builds, and name
  resolution by the static build), Ubuntu 22.04 (glibc 2.35, the documented minimum) and openSUSE Tumbleweed.

## 0.1.0 - 2026-12-14

The first public release: an experiment in a shell that does its own work in one process, on threads. Everything in it is **experimental**. It is a
research prototype for Linux x86_64 with glibc, built from source; it is not a drop-in replacement for any tool it
imitates, and it is not a sandbox (see [SECURITY.md](SECURITY.md)).

- **One process, native threads.** Subshells, pipeline stages, `$(…)` and most bundled utilities run as threads with
  their own file descriptor table and working directory, joined by ordinary kernel pipes. External programs and
  background jobs (`&`) are real processes.
- **One runtime, ten languages.** Every language but jq is a frontend that compiles to Lua (`--dump` shows the
  result, except in zsh); jq is an interpreter written in Lua. The
  same binary runs, by the name it is started under:
  - `dialectsh`: dialectsh script, a new language with Kotlin's syntax, exact numbers, lists, maps and data
    classes, in which commands, SQL, regular expressions, jq and awk live in blocks and take script values as
    arguments, never as text;
  - `dialectsh-sh` (POSIX sh), `dialectsh-bash` (bash 5.3), `dialectsh-zsh` (zsh 5.9 scripts),
    `dialectsh-nu` (a subset of Nushell 0.117);
  - `dialectsh-make` (GNU make 4.4.1), `dialectsh-just` (a subset of just 1.59), `dialectsh-ninja` (ninja 1.13),
    `dialectsh-task` (a subset of go-task 3);
  - `dialectsh-jq` (jq 1.8).
- **Refuse rather than guess.** Outside each frontend's supported subset, the aim is a message saying what is not
  supported, before anything runs where possible. Each frontend's page lists its refusals, its known differences
  and its measured compatibility: [docs/frontends/](docs/frontends/README.md).
- **Bundled utilities** from toybox and onetrue-awk, plus utilities written in Lua, can run in-process.
  Without a policy, the runtime passes options it recognizes as unsupported to the next program of that name
  on `PATH`. Under a policy these calls fail with status 2 by default (see [docs/architecture.md](docs/architecture.md)).
- **Policy hooks** (`DSH_POLICY`): the commands of every language reach the same hooks after expansion, for audit
  logs and dry runs. They are not a security boundary.
- **Interactive prompts** for dialectsh script, sh and bash, with a line editor, completion and history. zsh and nu
  run scripts only.
- **Builds** with only a POSIX sh and a C11 compiler: a development build that reads its Lua runtime from disk, and
  a release build that carries it inside one executable.

Known limits of 0.1, measured: startup, shell arithmetic loops and bulk text processing with the bundled utilities
are slower than in dash and bash; in `dialectsh-sh`, command substitutions and short pipelines are faster than in both,
and `while read` over a regular file was faster than bash in a later run on a host without dash. See
[What it costs and what it saves](docs/architecture.md#what-it-costs-and-what-it-saves) and
[Supported platforms](docs/architecture.md#supported-platforms).

### Known issues

**sh and bash**

- In `dialectsh-sh`, `$?` is replaced by the status of a command substitution expanded earlier in the same command (`test -x f; printf "%s %s" "$(basename f)" "$?"`). Save `rc=$?` first.
- In `dialectsh-sh`, `VAR=x cmd` for an external command does not stop at a read-only `VAR`, and a guarded `. file || exit` suppresses `set -e` inside the sourced file.
- In `dialectsh-sh`, `set -n` inside a script stops only the lines after it: commands later on the same line, in the rest of the same compound command (a loop or `if`) or in the rest of a function still run. In an interactive `dialectsh-sh`, `set -n` stops every later command, `set +n` included; bash and dash ignore it there. Use `sh -n file` to check syntax.
- In `dialectsh-sh`, `?` and `*` in `${x#…}`, `${x%…}` and the other pattern removals count bytes, not characters, so `${x%?}` on `café` leaves a broken byte; a multi-byte `IFS` character joins `"$*"` with only its first byte; and `"${@#pat}"` in an assignment or a redirection joins the trimmed words with a space where bash uses the first `IFS` character (the same as with the default `IFS`). `dialectsh-bash` handles all three like bash: run such scripts with bash.
- In `dialectsh-sh`, an EXIT trap set inside a function called as `VAR=x func` sees the caller's value of `VAR`, not the temporary one.
- In `dialectsh-bash`, EXIT trap output from a background pipeline stage, a timed or negated background group, or an exit inside a nested redirected group can go into the pipe or outside the intended log. Redirect the trap explicitly.
- In `dialectsh-bash`, a background reader (timed, nested, or reading `<&0`) can consume its caller's input, including rows of a redirected `while read` loop. Redirect it from `/dev/null`.
- In `dialectsh-bash`, a process substitution in a negated background command can read empty input. Pass the input file explicitly.
- In `dialectsh-bash`, a later process substitution can discard the saved status of an earlier `$!`; a CHLD trap for an external command that follows a pipeline can see that pipeline's `PIPESTATUS` (`false | true; /bin/sh -c 'exit 7'` shows `1 0`; read `$?` in the trap); and with `lastpipe` and `pipefail`, a background pipeline ending in a function that calls `exec` can hide a producer failure from `wait`.
- In `dialectsh-bash`, `GLOBIGNORE` matches path by path: `a/*` does not ignore `a/build/f.log`, where bash's `*` crosses `/`, and `a` ignores everything under `a`. With `nocaseglob` it can miss accented names that differ in case. Spell out the paths to ignore.
- In `dialectsh-bash` with `globstar` enabled, `./**/` omits the starting directory `./`.
- In `dialectsh-bash`, `( [[ a -ef b ]] >a )` inside a subshell does not see a symlink `b` to `/dev/stdout` as the same file.
- In `dialectsh-bash`, a cached relative link to dialectsh can hide a local wrapper after `cd`. Run `hash -r`.
- In `dialectsh-sh` and `dialectsh-bash`, `jobs` can omit the output file of a stopped `command grep`.
- In interactive `dialectsh-sh` and `dialectsh-bash`, Ctrl-Z does not stop a foreground pipeline such as `sleep 20 | cat`; Ctrl-C ends it.
- In `dialectsh-bash`, a CHLD trap can fire once more than in bash for an earlier background subshell.

**Interactive prompts**

- In interactive `dialectsh-bash`, resizing the window can move recent output into scrollback. Background jobs
  can start and finish without a notice.
- In `dialectsh-bash`, recalling a command can turn a newline inside a quoted argument into `;` followed by a space.
- In `dialectsh-bash`, replaying a paste that contains a `:p` history preview can repeat only the trailing command, and a failed history substitution can discard later commands in the same paste.
- In `dialectsh-bash`, Ctrl-O can lose the following entry after you edit a recalled command, browse history and return to the draft.
- In `dialectsh-bash`, Ctrl-Z can leave `grep -P hi /dev/stdin >one` reading the next command line. Use `-` for stdin.
- At the dialectsh prompt, a trailing backslash does not continue the line.
- With `TERM=dumb`, the line editor still sends cursor and bracketed-paste escape sequences.

**dialectsh script**

- In `mapAsync`, a bare `run { … }` prints its output and returns `null`. End it with `.text()` to collect the output.
- An unawaited `async` assertion inside a dialectsh test can fail while the suite passes. Call `.await()` in the test.
- The default atomic `writeText()` replaces the file created by `File.createTemp()`. Call `deleteOnExit()` after
  the final write to register the replacement for cleanup.
- `copyRecursively(overwrite=true)` can wait for a reader or send data into an existing destination FIFO. Use a fresh destination directory.
- A document map's `copy()` shares nested values with the original.
- Plain `glob()` can miss multibyte names with `?` or bracket patterns. For example, `glob("?.c")` can miss
  `é.c` where `File(".").glob("?.c")` finds it.
- `Table.fromJsonLines` refuses an integer past 63 bits, as `parseJson` does (quote large IDs as strings), and it and `jsonLinesStream()` reject a leading UTF-8 BOM that `parseJsonLines()` accepts (strip it first).
- `yamlSet` can remove a later comment from a value such as `Graduation, '24` after a list dash and a block marker on separate lines.
- `parseYaml()` can drop text after a ` #` inside a quoted value that spans lines in a flow list or map (`[...]`, `{...}`). Use a block list or keep the quoted value on one line.
- `toXml()` can keep a legacy encoding declaration while writing UTF-8. Convert the document and its declaration to UTF-8 before editing.
- In policy hooks, the `argv` of `declare`/`typeset` array declarations carries an internal marker (a NUL byte followed by `arr1`) after the `=`.
- Reading JSON, YAML or TOML refuses a number that has no exact value within 63 bits of numerator and denominator and that a Double would round (`123456789012.123456789`). Quote it in the document to keep it as text.
- `toToml()`, `toJson()` and `toYaml()` write a whole number that was read as `1.0` as `1`, which a TOML reader takes as an integer. Use `tomlSet` to change one value and keep the rest as written.

**make, just, ninja and task**

- `dialectsh-make` can split prerequisites at escaped spaces. CMake builds in paths with spaces can fail, and
  GCC `.d` files can cause needless rebuilds.
- In `dialectsh-make -e`, a `?=` default in the makefile plus a target-specific assignment gives the environment value where GNU gives the target's. Avoid `-e` with target-specific assignments.
- In `dialectsh-make`, with a bare `export`, a variable defined only for a target (`all: NEW = yes`, with no global definition) is not exported to recipes and `$(shell)`; export the variable by name (`export NEW`). A variable name that is not a shell identifier (`APP-MODE`) cannot be exported, and `undefine APP-MODE` of such a name inherited from the environment stops the build.
- In `dialectsh-make`, a job count above 65535 (`-j65536`) or a negative one (`--jobs=-1`) runs jobs without a limit and without a jobserver, where GNU make keeps the count; `-j1` is not passed on in `MAKEFLAGS`.
- In `dialectsh-make`, grouped targets can stay stale when only one member has an extra prerequisite.
- In `dialectsh-make`, bare `.NOTINTERMEDIATE:` can leave generated intermediates subject to deletion. Name the files explicitly.
- In `dialectsh-make`, `undefine .DEFAULT_GOAL` can expose a Lua error on the next rule. Reset the goal with `.DEFAULT_GOAL :=`.
- In `dialectsh-make`, secondary expansion of a child's prerequisites can miss target-specific variables inherited from its parent.
- In `dialectsh-make`, `make -C` with a command-line `!=` or `:=` assignment that creates the makefile or directory runs after the makefile is selected.
- In `dialectsh-make`, an extra argument to `$(file <name)` can be ignored, letting an enclosing write replace a file. Check the input separately.
- In `dialectsh-make -j`, a `.WAIT` barrier can lose its effect across separate declarations of the same target (keep the sequence on one rule), and `.NOTPARALLEL: target` can leave prerequisites of a double-colon rule running concurrently.
- In `dialectsh-just`, a double-quoted dotenv path containing `\t` can get a tab instead of a parse error, and trimming a non-UTF-8 value from `.env` can expose a Lua error. Save `.env` as UTF-8. An unquoted `\n` in a `.env` value loses its backslash instead of becoming a newline; double-quote the value.
- `dialectsh-ninja -t clean` stops at the first unknown target and cleans none of the targets named after it. Name only existing targets.
- In `dialectsh-ninja`, after a build with `deps = gcc`, `-t query` can repeat the source and reject a header learned from the depfile.
- In `dialectsh-task`, a computed `ref` using `splitList` can turn a list into bracketed text. For comma-separated values use `for: {var: SERVICES, split: ','}`.
- In `dialectsh-task`, a list wrapped in `value:` can leave templates literal in a loop. Use a direct list such as `APPS: ['api:{{.TAG}}']`.
- In `dialectsh-task`, `.TASK_EXE` can expand to bare `task` even after an absolute launch. Use `task: child` when the executable is outside PATH.
- In `dialectsh-task`, a timeout can hide a template error in a deferred child task, and a second timeout inside deferred cleanup can skip the innermost deferred command.
- In `dialectsh-task`, a variable holding an integer of 20 or more digits stops the whole Taskfile with "Parsing Int Base 10 failed". Quote the value.

**Text utilities**

- Error messages of many bundled utilities (find, sed, grep, sort, xargs, date, expr, patch, dos2unix and others)
  are worded differently from GNU's; output and exit status are meant to agree.
- Bundled `grep` with context options omits the `--` line between groups from different files, prints `-b` offsets only on matching lines, and with `-m` leaves standard input at its end instead of after the last match. Run one `grep` per file, and read the rest with `sed -n` instead of relying on `-m`.
- `grep -PL`, and `grep -Ff` with an empty pattern file, can wait for EOF on a named pipe. Check the pattern file first.
- On piped input, `grep -Ic` can print zero and exit successfully if a match precedes the first NUL. Check the count.
- `grep -rP --exclude-dir=src/vendor` can still search the explicit operand `src/vendor`. Use a basename if excluding every directory named `vendor` is acceptable.
- `find` evaluates its expression in the order written, as POSIX and bfs do: `-delete` before `-o` can remove files
  that GNU find, which reorders `-name` tests ahead of it, would keep.
- Bundled `seq` can still omit the last value when the operands need more than 18 decimal places or
  exceed the scaled integer range. For example, `seq 0 .1 .3000000000000000000` prints only three values.
- Bundled `awk -v` keeps a literal newline after a backslash where GNU awk joins the lines. Join continued lines first.
- Bundled `iconv -c -f SHIFT_JIS -t ASCII` can leave a stray ASCII letter (the trail byte of a two-byte character it cannot convert).
- Bundled `numfmt` prints a decimal point for IEC values in a German locale and rejects inputs such as `1,5K`; `--to=iec` is slow on long listings.
- `ls -lh`, `du -h` and `df -h` round sizes down where GNU rounds up (1500 bytes shows as 1.4K).
- Bundled `cat -v`, `-e` and `-t` can report success when a later input names the output file. Keep the output outside the input glob.
- Bundled `tail -f <file` (input redirected from a file) fails with "tail: xnotify_add overflow" and status 1, where GNU follows the file. Use `tail -f file`.
- Bundled `timeout -k 0` can kill a command during its TERM cleanup (omit `-k`), and `timeout -s INT` can wait indefinitely on a bash readiness loop run through `"$BASH"`.
- Bundled `md5sum` and its family exit 1 without a message for a directory.
- `sha256sum --status -c` can skip a tab-separated binary entry in a mixed list and report success. Use a space before `*`.
- Bundled `file` applies later options to earlier `-f` lists and returns 1 for an empty list.
- Bundled `stat -c %W` and `%w` print `?` instead of the birth time.
- Bundled `uudecode` treats a header filename of `-` as a file (use `-o -`) and can succeed on a partial input with no end marker.
- Bundled `wc` does not count a no-break space (U+00A0) as a word separator, and pads counts for several files to a fixed width where GNU uses the width of the largest count.
- Bundled `sed` does not support the `F` command; `sed -i` does not keep a file's ACL entries; and two `w /dev/stdout` commands on input without a final newline join their copies.
- Bundled `sed` reads the GNU control escape `\cX` as the letters `cX`, so `sed -i '/\cM/d'` deletes lines containing `cM` instead of lines with a carriage return. The GNU numeric escapes `\dNNN` and `\oNNN` are read the same way. Write `\r` (or another escape GNU and POSIX both take) instead.
- Bundled `xargs -I` ignores a following `-n`.
- In bundled `sed`, `.` does not match a NUL byte, so `s/.*/[&]/` ends the match at the first NUL. Anchor with `s/^/[/; s/$/]/` instead.

**patch**

- Bundled `patch` applies unified diffs only, all or nothing per file: a failed hunk leaves the file unchanged and writes no `.rej`. It refuses context and normal diffs, git rename, copy, mode-change and binary metadata; its fuzz is stricter than GNU patch, including at the start or end of a short file.
- A truncated creation patch from `/dev/null` can leave an empty destination. Check the destination before retrying.
- Bundled `patch` refuses a diff whose last line has no final newline (for example `printf %s "$(git diff)" | patch`), because it cannot be told apart from a truncated patch. Pipe the diff without command substitution.
- A git `new file mode` or `deleted file mode` header whose path is shorter than the `-p` count is skipped with exit status 0.
- Bundled `patch` can truncate a replacement line at a NUL in a forced-text diff.

**Archives and files**

- Bundled `cpio -i` extracts `../` members and through symlinked directories, like GNU cpio's default. Use `--no-absolute-filenames` where supported, or extract with `tar`.
- Bundled `tar x` ignores a `-C` placed after the member names, like GNU tar. Put `-C` before the names.
- Bundled `cp -rT` / `mv -T` onto an empty existing directory fail with "is a directory".
- Bundled `tar` will not replace a symlink that points outside the destination. Remove the link first.
- Bundled `tar` refuses the old option form without a dash for append and update (`tar rf x.tar a`, `tar uf …`: "Unknown option", nothing changed). Use `tar -rf` / `tar -uf`.
- `zip` can store the same file twice when it is named twice, or with different spellings (`x x`, `sub/./y` and `sub/y`, or `-r sub sub/y`). With `-j`, two different files with the same base name are both stored under that name, and a later update of that name replaces both. In `zip -x` and `unzip -x` patterns, a bracket expression containing `%` (`[%d]`, `[0-9%]`) can match the wrong names or be refused.
- `unzip -p` does not report a failed write to its output other than a closed pipe (a full disk or a file-size limit), like Info-ZIP's `unzip`; check the extracted size when that matters.
- Bundled `zip` and `unzip` hold a whole entry in memory; entries larger than about 1 GB can fail with "not enough memory".
- Bundled `cpio -p` without `-0` fails with "unsupported child setup in a threaded utility". Use `find … -print0 | cpio -0pdm`.
- Bundled `split` keeps the default two-letter suffix and stops with "bad suffix" after 676 parts, where GNU widens it. Pass `-a 3` (or more) for large splits.
- Bundled `split -n N` refuses pipes and FIFOs. Save the input to a regular file first.
- Bundled `split -n N` on an empty regular file exits 1 and creates no parts.
- Bundled `cpio -iu` can restore a hard-link group that appears more than once in the archive as separate files.
- Bundled `rm -rf` can return 1 for a directory symlink with a trailing slash and stop a cleanup script under `set -e`.
- Bundled `zgrep` refuses UNIX pack files with status 2, and running the host script `/usr/bin/zcmp` fails with "diff: unrecognized option --__cmp" (the bundled `zcmp` works).
- `R.limits.memory` does not limit a bundled utility written in Lua (jq, zip, unzip, rg and others) when it runs as its own process (after `ulimit`, as the last command of `bash -c`), nor a shell started as its own process (`sh -c … &`); the bundled C utilities (awk, sort, grep, tar, xzcat) are limited there. Inside the shell's process (a subshell or a pipeline) all of them are limited.
- Under a policy without `R.hostfallback = true`, `tar -z` and `tar --zstd` fail with status 126 because they run the host `zcat` or `zstdcat`, and `zgrep` refuses its input. Decompress with the bundled `gzip -dc` or `zstd -dc` into the pipeline.
- Even under an audit-only policy with `R.hostfallback = true`, bundled `ln`, `link` and `cp -l` (and `cp -al`) refuse
  hard links and bundled `mkfifo` refuses FIFO creation.
- Under a policy, bundled `zless` hands a named pipe, or a file name starting with `-` after `--`, to the host `less` without checking it against the policy, and `zmore` on a terminal reports success when gzip cannot read a named pipe.

**jq**

- In `dialectsh-jq`, `input_line_number` can be zero when the first object occupies exactly 4,095 bytes before its newline.

**Nu**

`dialectsh-nu` is experimental in 0.1 and covers a subset of Nushell 0.117. Known gaps:

- `where x > 1` can stop with an error on `null`, as can `where x? > 1` on a missing field.
- Writing to a file that is still being read lazily can overwrite or empty it: an `each` input inside `do`, another `par-each` worker's input, `length` then `collect | … | save -f` inside `do`, or an `o>` target renamed while the pipeline runs. Write to a separate file.
- Bounded consumers (`first`, `take`, `bytes at`, `^head`) can wait for the end of a live or infinite upstream instead of stopping early.
- A pipeline whose external command writes a lot to stderr can stall when combined with a Nu filter or `complete`. Capture that command first.
- `complete` on `do { … }` can lose an earlier failing command's stderr, fail to report the exit status after `o> file`, or include an empty `stderr` field; `o+e>| lines` can lose an external command's diagnostic; and an external command inside lazy `each` can write to the terminal despite `e>`.
- `par-each` in a custom command can skip a piped `null` (start with `$in | par-each`), and consecutive top-level `par-each` calls start fresh workers.
- `touch -` can succeed without updating a file attached to stdout. Pass the filename.
- Under `do -i`, a failing element of a nested lazy `each` becomes `null` inside the row, where Nushell makes the whole row `null`. Add `| collect` inside the closure to get Nushell's result.
- After a `do -i` block over a collected file fails, a later `save -f` to that same file in the same script is refused with "pipeline input and output are the same file". Save to a new name and rename it.
- `extern --strict` and `export extern --strict` forward undeclared flags, and `run --full-reparse` can run the version read before a script edit.
- `help modules`, bare `overlay`, `overlay hide --keep-*`, `overlay list` after hiding an overlay, and `module` with a file path are not supported.
- CSV: a single unnamed column can turn its first row into the header on reopening, and `open file.csv | to text` prints one line per record, not per field.
- TOML: `open file.toml | … | save -f file.toml` drops the file's comments, where Nushell keeps them.
- TOML: a local time with seconds 60 (`t = 12:34:60`, a leap second) stops the file from opening ("bad time"), where Nushell reads it.
- YAML: saving can turn a quoted `"<<"` key into a merge, and a `|+` block or a backslash before a blank line can gain or lose a newline.
- Dates: `format date "%Y"` omits leading zeros for years before 1000, and a TOML timestamp with more than nine fractional digits stops the file from opening.
- `str contains -i`, `str starts-with -i`, `str ends-with -i` and `sort -i` treat `ß` differently from Nushell.
- Under a policy, a built-in such as `echo hello o> file` can log `exec` before the output file's `open` event.
- `open r.json | do -i { take 1 } | save -f r.json` keeps the taken rows where Nushell refuses the same-file save.
- Under `do -i`, a pipeline ending in `reverse`, `par-each`, `update` or `compact` over a failing conversion can give `null` or drop the failed row.
- Under `do -i`, `select id` over a row missing `id` makes the whole result `null`, where Nushell makes only that row `null`. Write `select id?`.
- YAML: keys `null` and numbers with leading zeros (`001`) are rewritten as `""` and `"1"` on save, where Nushell refuses the file.
- TOML: a string shaped exactly like a local time (`"12:34:56"`) is written back by `to toml` as an unquoted local time, and `to yaml` of a TOML datetime is refused ("unsupported: to yaml of a datetime").
