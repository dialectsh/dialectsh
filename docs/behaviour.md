# How dialectsh behaves

dialectsh runs dialectsh script and ten other languages on one runtime. This page states the rules they share,
why, and where 0.1 does not keep them yet. Everything in 0.1 is experimental; `dialectsh-nu` covers a subset of
Nushell, and `dialectsh-python`, the most experimental, a subset of Python 3.13.

## Unsupported input is refused

When dialectsh recognises input it does not support, it stops with a message, before anything runs where it can,
instead of substituting a nearby behaviour. A refusal costs one edit; a plausible wrong result can go unnoticed.

```console
$ dialectsh-make --print-data-base
dialectsh-make: unsupported: the option --print-data-base: GNU make has it, dialectsh-make does not; for the value of a variable, use: --eval='show: ; @echo $(NAME)' show
```

`dialectsh-nu -c 'print 1; http get URL'` stops before `print 1` runs, naming `http get` as not implemented. Some
checks come later: a syntax error in a `run { }` block stops a dialectsh script before its first line, but an
`sql { }` block is checked when it runs. Not every unsupported input is recognised; some are accepted and behave
differently. The frontend pages and the [known issues](../CHANGELOG.md#known-issues) list those that are known.

## A value is data, not code

In dialectsh script, a value enters a command, an SQL query or a regex as one argument, one bound parameter or
escaped literal text. It is never pasted into the code, so there is no quoting to get wrong:

```console
$ cat demo.dsh
val name = "a b; rm -rf ~"
run { printf '[%s]\n' $name }
$ dialectsh demo.dsh
[a b; rm -rf ~]
```

Only a command told to run text as code, such as `sh -c $code`, reads it as code. A value that changes a block's
code is a vulnerability: see [SECURITY.md](../SECURITY.md).

## An ambiguous input needs an explicit choice

Where input has several plausible meanings, dialectsh asks instead of picking one. A YAML `mode: 0644` is refused,
and the message names `parseYaml(leadingZero = "text"), "octal" or "decimal"`. An empty list as a command argument
is an error, where sh would run a bare `rm`; `${x?}` says "maybe nothing". `.scalar()` on a query with no rows
fails and names `firstOrNull()`. Text that reads as a number is not added to or compared with a number:
`"10" + 5` and `"10" == 10` stop and name `s.toInt()` and `n.toString()` (see
[text is not a number](tour.md#text-is-not-a-number)).

## Numbers are exact, or the operation is an error

```console
$ dialectsh -c 'println(7 / 2, 7 div 2, 0.1 + 0.2 == 0.3)'
3.5 3 true
```

Integers have 64 bits (−2^63 to 2^63 − 1); an overflow is an error that names `x.toDouble()`. A fraction is not quietly made into a
command argument: `seq 1 ${n / 4}` with `n = 10` stops with "2.5 has a fraction part, so it is not a command
argument". A JSON integer too large to hold is refused, by `parseJson()` and by `Table.fromJsonLines`.

The rule covers exact operands: adding a Double gives a Double, document readers give a Double for `1e300`, and
`dialectsh-jq` uses floating point, as jq does. Bundled utilities that print sizes round them, and some round down where GNU rounds up (`ls -lh`);
they are known issues.

## A failed command raises an error

In dialectsh script, `run { false }` stops the script with `false: exit status 1`, and in a pipeline the rightmost
failure counts. An HTTP status of 400 or above raises too. Expected outcomes are handled by name: `.ok()`,
`.status()`, `.result()`, `.allow([grep: 1])`, `expectSuccess = false`. The shell frontends keep their own rules
(`set -e`, `pipefail`).

## The risky alternative is an option with a name

Where the usual behaviour could lose data, the default is cautious and the alternative is written in the script,
where a reviewer sees it:

- `copyTo` stops with `c2: File exists; to replace it: overwrite = true`.
- `writeText()` replaces a file atomically, and refuses a file with several hard links unless `atomic = false`.
- File reads stop at 64 MiB and name `lineSequence()` or `maxSize = n`.
- `--install-links` never replaces a file that is not already a link to dialectsh.

An unknown `TZ` is a documented exception: dialectsh uses UTC without a message, as GNU `date` does.

## Edits keep the rest of the file, or are refused

`yamlSet`, `tomlSet` and `jsonSet` change one value and keep the text around it: `yamlSet(".port", 8080)` turns
`port: 80  # local` into `port: 8080  # local`. An edit that cannot keep the rest is refused with the reason. A
value reached through a YAML anchor is refused because editing it "would change every user of the anchor", and
`toYaml()` of a document read with comments asks for `yamlSet` or `lossy = true`. `dialectsh-nu` refuses to save
into a file the same pipeline is still reading, as Nushell does.

Known exceptions: `yamlSet` can drop a later comment in one list layout, and some Nu saves lose or change detail
(TOML comments, some YAML keys).

## Messages say what to write instead

A message points at the source and, where there is a usual fix, names it in the language's own terms:

```console
$ dialectsh -c 'val xs = [1,2]; println(len(xs))'
eval:1:25: unknown name 'len'; write xs.size for a list or map, s.length for a string [D5]
  1 | val xs = [1,2]; println(len(xs))
    |                         ^
```

A message for something that the original program has and dialectsh lacks is meant for people and agents alike: it is
one line that lets the next command succeed. It has three parts, in this order:

1. what was refused, by its name, with the file and line where there are any;
2. that the original has it and the program here does not, so that it is not taken for a typing error;
3. what to do instead, in words that say how good the replacement is:
   - `use: X` does the same;
   - `nearest: X (DIFFERENCE)` does not quite, and the parentheses say what is different;
   - `without it: LOSS` says what is missing when you leave the option out; `leave it out` alone stands only where that
     changes nothing: it is what happens anyway, or the condition before it says when;
   - `run /usr/bin/NAME` is the original program, when it is installed and may run;
   - `there is no replacement here`, with what would be missing where that is not plain: nothing is offered in place of a
     protection such as `awk --sandbox` or `zip -e`, and nothing that could overwrite, delete or signal more.

A condition such as "for an archive without a name twice" stands before the command and is part of it. A command that writes
puts what it needs on the way into a new directory, `d=$(mktemp -d)`, or begins with `mkdir D`, which stops the rest when
`D` exists; the original file is replaced last, or left to you. Its steps are joined with `&&`, so that a failure ends it. Where a
part of a pipeline can fail unseen, the message says that.

```console
$ DSH_NOFALLBACK=1 dialectsh -c 'run { tar --totals -cf a.tar d }'
tar: --totals: GNU tar has this option, the built-in tar does not; without it: no line with the number of bytes written; stat -c %s a.tar gives the size of the archive
eval:1: tar: exit status 2
```

The files and values of the refused call are in the command where they can be shown, quoted for a shell. The words in
capitals are yours: `F`, `NAME`, and `D`, a directory that does not exist yet. The value of an option is shown only where the
replacement needs it, and never a password. Other options of the same call that are missing
too follow after `also not here:`.

A name that the original does not know either gets the original's own message, such as `unrecognized option '--foo'`; a
frontend says `does not know it: check the spelling` of a name that is in none of its tables. No message suggests to weaken
a policy or to leave `--untrusted`, or names a way around them: where the original program would do what is refused, the
message says why it is not run. The status is the same with and without a replacement.

The words are in one place, `proto/lib/rt/hints.lua`, with a table for each program in `proto/lib/rt/hints/`. Our tests
have a case for each hint. They prove that the message is written as recorded; that the command in it,
with values for the words in capitals, runs here without a program of the host; and that on the input of the case it gives
what the original program gives (for `nearest:` and `without it:`, the part that stays the same). A command that writes runs
a second time where its names are taken already, and must leave those files alone. The tests cannot check a condition or the words in
parentheses: whether they name all that differs is a person's judgement, nor do they prove the same for other input. Some hints are in words, such as "write the name out": there the tests run an example that a person
has judged, and count them. A case is not compared where the machine has no original program with that option.

Some refusals name no replacement, bundled utilities word errors differently from GNU's, and a few known issues show
an internal Lua error.

## Where the work runs

`PATH` order decides, in every frontend and in `run { }`. When the first match is the system's own copy of a bundled
utility, dialectsh runs its own version in-process; any other program runs as itself:

```console
$ PATH=$PWD/fake:$PATH dialectsh -c 'println(run { echo a | grep a }.text())'
FAKE-GREP
```

Without a policy, a call that a bundled utility recognises as unsupported, such as `dd conv=swab`, goes to the
next program of that name on `PATH`. Bash mode outside the C locale uses the system's `sort`, `join`, `comm` and
`uniq` for collation. With `DSH_NOFALLBACK=1` such a call fails instead (status 2, the option named), so a
script that passes there does not depend on the host's tools. The C library, time zone data and CA certificates
come from the host.

Dates follow `LC_TIME` on glibc, as GNU date, GNU ls and gawk do: `date` (names, `%c %x %X %r %p` and its default
format, glibc's `_DATE_FMT`), the month names of `ls -l` and awk's `strftime()`. `LC_TIME=de_DE.UTF-8 date` prints
`Di 9. Jun 10:13:20 UTC 2026`, and `LC_ALL` overrides it. Under `C`, `POSIX` or a locale that is not installed the
names are English on every C library. Reading dates stays English (`date -d`, `touch -d`), as in GNU date, and so do
`date -I`, `date -R` (`--rfc-email`), `date --rfc-3339=date|seconds|ns` and `ls --full-time`. Builds on musl or
Bionic always print English names: there dialectsh's own strftime formats the time and ignores the locale. The
bundled `date` prints `-I`, `-R` and `--rfc-3339` itself, byte for byte as GNU date, also where no GNU date is
installed.

Work the shell waits for runs on threads. A bundled utility runs as a thread only after build checks, differential
tests and a sanitizer run; others, such as `tar`, run as child processes, as do `&` jobs. `DSH_STATS=1` prints what
a run started.

## Under a policy, gaps are refusals

Under a policy (`DSH_POLICY`), what would get past the hooks is refused by default. With the audit policy from
[architecture.md](architecture.md#hooks-and-policy):

```console
$ DSH_POLICY=$PWD/audit.lua dialectsh-sh -c "awk --sandbox 'BEGIN { print 1 }'; echo \"status \$?\""
awk: --sandbox: gawk has this option, the built-in awk does not; run /usr/bin/gawk if the policy allows it
audit: echo status 2
status 2
```

(The advice after the semicolon depends on the machine: the program is named where gawk is installed.)

A policy file that cannot be read stops startup with status 125. A hook that fails denies the operation, so a
misspelt event field denies and lists the fields. Nested `sh -c`, `env`, `xargs` and make recipes reach the same
hooks.

Documented exceptions: `R.hostfallback = true` lets the host program run, a redirection's file is created before
a command is denied, and an external program is seen only as it starts. Bundled `zless` hands some inputs to the
host `less` unchecked (a known issue). A policy is not a security boundary.

## Compatibility is measured, and differences are listed

A frontend is compatible on a case when the reference tool and dialectsh give the same result for the same input.
Each [frontend page](frontends/README.md) says which results it compares (output, errors, status, files), against
which reference, and how. A full score on cases this project wrote is not a claim that any script will run; scores
on public suites are stronger evidence, and usually lower.

The frontend pages list what is refused and what is known to differ. Some differences are deliberate:
`dialectsh-make` compares two negative numbers in `$(intcmp)` by value, where GNU make 4.4.1 compares them backwards.
Where dialectsh matches the reference, surprising behaviour is not a bug. A difference that is not listed is a bug,
and so is any silently wrong result, listed or not: the known issues are bugs not yet fixed.

The [awk page](awk.md) lists what the bundled awk has of GNU awk and where it differs.

### Reading tar archives

For ordinary `tar -tf archive` and `tar -xf archive` calls, the bundled reader checks the named file for
headers that need conversion before reading it. This includes PAX paths with an empty legacy name and GNU
volume labels. A label appears in the listing and creates no file. A bad PAX timestamp can leave the
member readable while the command reports status 2. Check the exit status even when the listing looks complete.

The same checks cover automatically detected gzip, bzip2 and xz files up to 1 MiB if their expanded data also
fits in 1 MiB. Larger compressed inputs, pipes and explicit compression options use the streaming reader, so
these header conversions may be unavailable. The reader limits per-file PAX metadata to 1 MiB on extraction
to avoid silently losing a sparse map.

Known differences from GNU tar include verbose listing formats, Solaris ACL records in listings, empty names,
recovery from corrupt headers and the permissions left on partial files after an extraction error. Sparse maps
with unusual extents or comments can also give different results.

A header of type `M` is the rest of a file that begins in another volume: it is listed, and `tar -x` says "Cannot
extract -- file is continued from another volume", goes on with the next member and ends with status 2, as GNU tar.
Headers of type `N` (long names of very old GNU tar) and `A` (Solaris access control lists) are taken for metadata: they
are left out, in listings too, without a message, status 0. GNU tar extracts both as regular files, with a message.

### Extracting into a directory that others can change

`tar -x` writes nothing outside the directory it extracts into, whatever links the archive or the directory has. It
holds the directory each member goes to while it makes the member, so that also holds when another process moves
directories or puts links in their place meanwhile. The other process can still decide what is in the directory itself,
and with a policy or `--untrusted` a new file may be created outside before `tar` sees the exchange: it stays empty, also
when the other process gives it a name in the right directory, and the member is refused with a message.

This is not so for `cpio -i` and `cpio -p`, `unzip`, and Python's `zipfile` and `tarfile`: they look at a name and then
use it, and somebody else who can write to the directory at that moment can put a link in between and have files
written, or their owner, mode and time set, elsewhere. `cpio` also follows links to directories which are there or which
the archive itself made, as GNU cpio does. Extract into a new directory that only you can write to.

Ctrl-C, TERM or HUP ends `tar -x` and `cpio -i` at once. A file named `.tar-` or `.cpio-` and 16 or fewer hexadecimal
digits can then stay behind, a link or file that was about to take its place, and directories keep the mode and time they
had while they were filled. Run the command again, and delete such files.
