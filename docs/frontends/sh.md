# sh

**Status: experimental.** `dialectsh-sh` runs POSIX sh scripts.

```console
$ dialectsh-sh script.sh args
$ dialectsh-sh -c 'seq 1000 | grep 7 | sort -n | tail -1'
997
```

A link named `sh` runs the same mode, and so does `dialectsh --dialect sh`. Started at a terminal with no script, it
is an interactive prompt with completion, history and job control for single external commands.
This also applies to `sh` started from a dialectsh-bash or dialectsh-sh prompt.

Ctrl-Z stops a single foreground external command reading from the terminal, even with output redirected to a file.
This also works for the bundled `cat`, `grep -P hi >one` and executable shell scripts such as `./ask`.
Scripts held open for an execution policy run in-process and cannot be stopped with Ctrl-Z.
Use `bg` to continue a job in the background.
If it tries to read from the terminal there, it stops again. The most recently stopped job gets `+`
in `jobs` and `fg` without an argument resumes it. The listing includes output redirections,
so you can distinguish `grep hi >one` from `grep hi >two`.
Ctrl-C during another command leaves background jobs running.

## What works

The POSIX shell language: words and expansions, quoting, here-documents, functions, traps, redirections, pipelines,
`$(…)` and arithmetic, the special builtins. Subshells, pipeline stages and `$(…)` are threads, and the utilities
in a pipeline (`grep`, `sort`, `sed`, `awk`, …) are dialectsh's own and run as threads in the same process.
Programs it does not ship are started as usual, and a background job (`&`) is a real process.
Without job control, a background job reads from `/dev/null` unless redirected, even inside
a loop reading from a pipeline.

A pathname pattern ending in `/`, such as `projects/*/build/`, matches only directories,
including symbolic links to directories. Each match keeps the trailing slash.
In a UTF-8 locale, `?` in a pathname or `case` pattern matches one character, so `?.txt`
matches `漢.txt`. In the C locale it matches one byte. Parameter trimming such as
`${name#?}` still operates on bytes and can split a UTF-8 character.

In an assignment like `dirs=${search:-~/bin:~/tools}`, both unquoted tildes in the
default expand to the home directory. Quoting the entire default keeps them literal.

Testing a command's status leaves `set -e` in effect inside its command substitutions.
In `if dir=$(set -e; cd build; pwd -P)`, a failed `cd` stops the substitution and the condition fails.

`${#value}` counts bytes in the C and POSIX locales. It treats other locales as UTF-8,
counting characters for valid UTF-8 and bytes otherwise. The first nonempty setting among
`LC_ALL`, `LC_CTYPE` and `LANG` applies, defaulting to C.
Invalid octal numbers and excessive variable recursion in arithmetic expansion give a diagnostic
and status 2 in a noninteractive shell.

The sh frontend also accepts several extensions found in ash scripts.

* `. ./setup one two` gives the file its own positional arguments. With no arguments the file
  shares the caller's parameters, so a `shift` in the file affects the caller.
* `${v:offset:length}` extracts a substring of a scalar. Omit the length to take the rest.
  Use a space before a negative offset, as in `${v: -2}`, to distinguish it from `${v:-default}`.
  `${v/pattern/text}` replaces the first match and `${v//pattern/text}` replaces all matches.
* Arithmetic accepts prefix and postfix updates of variables, comma expressions and explicit
  bases from 2 through 36. For example, `$((10#$day))` reads a zero-padded day as decimal.
  Decimal literals wrap in signed 64-bit arithmetic. `let` evaluates its arguments in order
  and succeeds when the last expression has a nonzero value.
* The forms `function name { ...; }` and `function name() { ...; }` define shell functions.
* `export -n name` keeps the shell variable and removes its export attribute.
* `read` accepts a character limit (`-n`), delimiter (`-d`), timeout in seconds (`-t`) and terminal
  prompt (`-p`). Use `read -r -d '' path` for a NUL-delimited pathname. `read -t 0` checks
  readiness without consuming input.
* Setting `OPTIND=0` restarts `getopts`. Set `OPTERR=0` to suppress its diagnostics.
* Inside a function, `local name` inherits the current value and export attribute. Use
  `local name=` to start with an empty value. Assignments before `local` take effect in the
  enclosing scope before the local binding is saved. Outside a function, `local` returns 1.
* `set -A names -- red blue` assigns an indexed array. Use `set -sA` to sort the values first.
  Arithmetic indices can refer to other arrays, as in `${names[order[i]]}`.
* A NUL escape ends the value of a dollar-quoted string. For example, `$'a\0b'c` yields `ac`.
* `printf` accepts hexadecimal byte escapes such as `\x41` in the format string.
  Both the format and `%b` arguments accept `\e` for the escape character.

In `printf '%b'` and `echo`, the escape `\c` stops output. An octal NUL followed by a literal `c`
(`\000c`) writes both bytes and output continues. A failed write by `echo` gives status 1 even
when `\c` ends the output. For a signed integer outside the 64-bit range, `printf` with `%d`
or `%i` prints the nearest endpoint, reports the overflow and returns 1.

With `%b`, both `\101` and `\0101` write `A`. With integer conversions, an omitted
argument supplies zero. An explicit empty string prints zero and gives status 1.
For unsigned decimal input, `printf` checks the magnitude before applying the sign.

A failed redirection on a simple command normally gives status 2. An empty pathname
or a redirection on a compound command gives status 1. Test for a nonzero status
when the same script must work across shells.

In a command substitution or subshell, put the closing `)` on its own line after
a here-document. The shell also accepts `END)` for a final delimiter `END` when
there is no later line containing the delimiter alone. A later standalone delimiter
takes precedence so a literal `END)` can appear in the body.

At startup, including in a nested `sh` or a `#!/bin/sh` script, the shell keeps an inherited `PWD` as its
logical directory if it is absolute, contains no `.` or `..` components and names the current directory.
After entering a symlink, `cd ..` follows the logical path. `cd -P ..` uses the physical parent of the
current directory even if the symlink has since changed. A nested shell can use `cd ..` to leave a
removed directory when its parent is still reachable.

A nested `sh -c` without a command string returns 2. In `DESTDIR=stage/ exec make install`,
`make` receives `DESTDIR` in its environment even without a prior `export`.
If `exec` cannot find a command, the shell runs
its exit trap before exiting with status 127. For command lookup, `command -v -- name` ends option
processing at `--` and `command -p -v name` searches the default path. A missing name gives
status 127 with `command -v`, as in dash and BusyBox ash (bash gives 1), and status 1 with `command -V`. Test for a
nonzero status in a portable script. Running a command with
`command -p` uses that path for lookup and preserves the caller's `PATH` in the environment.
When looking for an external command, sh skips directories and non-executable files
and tries later entries in `PATH`. If it finds only such candidates, execution returns 126.
If a cached path for a bundled utility no longer names an executable regular file, sh searches
`PATH` again.

A `SIGPIPE` that is ignored, inherited from the caller or set with `trap '' PIPE`, reaches every command, as in
bash and dash. Writing to a closed pipe then fails with an error instead of ending the writer. `echo` and `printf`
print `write error: Broken pipe` and return 1, external programs usually exit 1, and the script goes on. In a
non-interactive shell an ignore inherited at startup cannot be undone with `trap - PIPE`. At the prompt `trap -
PIPE` keeps it too, so the shell's own `echo` still fails with status 1 there. Interactive bash differs for its own
writes: it dies of `SIGPIPE` even under the inherited ignore, while the programs it starts keep the ignore, as with
dialectsh. The usual sources are systemd services (`IgnoreSIGPIPE=` defaults to yes) and
Python's `os.system` or `subprocess` with `restore_signals=False`. Start the shell with `env --default-signal=PIPE`,
or set `IgnoreSIGPIPE=no` in the unit, to get status 141 again. Under the ignore, the bundled `yes`, `seq` and `cat`
exit 1 without a message, and the bundled `awk` reports `write error on /dev/stdout` and exits 2.
Whatever the disposition, the bundled `awk`'s `print | "command"` to a command that has exited is a write error,
not `SIGPIPE`: it reports `write error on command` and exits 2, as gawk does (`fatal: print to "command" failed:
Broken pipe`); only its standard output dies of `SIGPIPE`. This holds in a dialectsh script's `awk { }` too.

`test -O file` and `test -G file` compare the file owner and group with the shell's effective user
and group IDs. A non-integer descriptor in `test -t` gives a diagnostic and status 2.

When given several files and a destination directory, the bundled `cp`, `mv` and `install` refuse
to reuse a destination name written by an earlier file operand. For example, `mv a/report b/report all/`
leaves the first report in `all/`, keeps `b/report` in place and exits with status 1.
`cp` also refuses to write through a symlink or hard link to a regular file it just copied
from another file operand. Recursive copies can still merge directories.
`cp` and `mv` report missing sources even with `-n`. Repeating a file as `a/report` and
`./a/report` in a copy gives a warning and succeeds.

Across filesystems, `mv` refuses to merge a directory into a nonempty directory. When moving a
regular file over a symbolic link, it finishes the copy before replacing the link itself.

The bundled `cp`, `mv` and `install` require a directory when a source ends in `/`.
Plain `cp` follows a source symlink for directory checks and for `-u` comparisons.
When copying contents with `--remove-destination`, it opens and checks the source before
removing the destination.
With `cp -u`, `-n` still keeps existing files and `-i` prompts only for a newer source.
When copying file contents to a dangling symlink, `cp -n` leaves the link in place and exits
with status 1. With `--remove-destination -n`, it skips the link successfully.
With `--remove-destination`, `-i` prompts even for a dangling link and `-u` compares the link's
own modification time. A regular file can replace an older link pointing to that file.
Forced hard linking and copying a symlink with `-a` also check the destination link itself
for `-i` and `-u`.
For `mv`, the last of `-f`, `-i` and `-n` takes effect. Declining an interactive overwrite
leaves both files in place and gives `cp` or `mv` status 1.

For `cp -s`, use an absolute source path when creating links outside the current directory,
including during recursive copies. Plain `cp -l` follows a source symlink. Use `-P` to link
the symlink itself, `-H` to follow command-line symlinks or `-L` to follow all symlinks.
An existing hard link to the source already satisfies the request. With `-li`, `cp` still asks
before accepting that link.
When `cp -lf` replaces a file, it creates the new hard link before removing the old name.
When merging directories, `cp -al` can replace a shared regular file with a link to the incoming
file. Other names for the old file retain their contents.
If a directory merge overwrites the first copy of a hard-linked file, `cp -a` copies
the next occurrence from the source instead of linking it to the replacement.

`install -m` applies a symbolic mode to zero permissions, so `install -m u=rw` sets mode
`0600` even for a source readable by everyone. An omitted class selects everyone regardless
of umask, so `install -m +rw` sets `0666`. With `-s`, the mode applies to the file left by
`strip`, even if it replaces its input or leaves it read-only. If `install -d` encounters a regular file,
it reports an error and leaves the file's ownership and permissions unchanged.

`tar` checks `--transform` before opening the output archive. Separate substitutions with
one semicolon and no spaces, as in `--transform='s/a/b/;s/b/c/'`. A trailing newline
after a substitution is an error and leaves an existing archive untouched.
For NUL-delimited file lists, put `--null` before `-T`. A NUL in a newline-delimited `-T` list
causes an error before the archive opens.

`tar --strip-components=N` requires a nonnegative count. Repeated slashes count as one
separator in member names and hard-link targets. If stripping leaves no name or target,
tar skips the member. If the hard link and its target name the same file, tar keeps it.

With `tar -xOv`, file contents go to standard output and names go to standard error.
A short read of a selected file or a failed write makes extraction fail. Tar reads
GNU sparse PAX 0.0, 0.1 and 1.0 members. It checks a 0.x map before writing: a map whose extents are out of
order, overlap, pass the end of the file or do not match the stored data is an error, and a file already there
stays as it was. So is a 0.x map in a per-file PAX header over 1 MiB, which GNU tar extracts.

`cpio` accepts a single `-H newc`. Copy-out (`-o`) reads filenames from standard input.
Repeated formats or positional copy-out names fail before the output archive opens.
Copy-out also rejects repeated `-o` and the extraction options `-d`, `-m`, `-u` and `--no-preserve-owner`.
For regular files, `cpio -iu` creates the replacement before removing an existing file.
For hard links it waits for the payload, the last link or the archive trailer before
replacing files. A repeated name leaves no extra link. End of input before the trailer
is an error. An interrupted group still awaiting data leaves existing files intact.
It releases each hard-link group's descriptor once it reads the payload. Groups with only
empty records can still hold a descriptor until the last link or the end of the archive.

The bundled `file` recognizes plain Netpbm pixmaps by their `P3` header and reports their dimensions.

The bundled `tee` treats `-` as standard output and writes that stream once. Use `./-` to
write to a file named `-`.

## Measured

The POSIX-level cases of three public shell test suites, 2,213 cases. A case passes when stdout and the exit status
match the suite's expectation; stderr is not compared. The dialectsh-sh column was measured with the 0.1.2 release build
on openSUSE Tumbleweed, the reference shells earlier in a Debian 13.8 container; 0.1.0 passed 1,752 (79.2%) there.

| Suite | Cases | dialectsh-sh | dash 0.5.12 | busybox ash 1.37 | mksh R59 |
| --- | ---: | ---: | ---: | ---: | ---: |
| FreeBSD sh | 458 | 446 | 397 | 398 | 405 |
| Oils | 1,241 | 1,196 | 1,157 | 1,136 | 982 |
| mksh | 514 | 396 | 242 | 246 | 509 |
| **total** | **2,213** | **2,038 (92.1%)** | **1,796 (81.2%)** | **1,780 (80.4%)** | **1,896 (85.7%)** |
| FreeBSD + Oils | 1,699 | 1,642 (96.6%) | 1,554 (91.5%) | 1,534 (90.3%) | 1,387 (81.6%) |

The mksh suite tests many ksh features, so the other shells score lower there; FreeBSD + Oils is the better
POSIX target. The suites have 2,920 cases in all: 516 are excluded (outside a Linux, 64-bit, no-terminal profile)
and 191 that fail on all three reference shells are skipped, the same for every shell.

The command, in a checkout of the compatibility repository,
[dialectsh/dialectsh-tests](https://github.com/dialectsh/dialectsh-tests), which holds the harness and the cases:
`./run.sh --dsh /path/to/dialectsh/proto/build --golden --suite posix`.

## Refused

No list of refused sh constructs is kept for 0.1. The bundled utilities refuse some unsafe operations; they are described above under What works (for example `cp`, `mv` and `tar`).

## Known differences

The POSIX suite includes cases that assume a particular shell's extensions or output.

- mksh arrays, integer attributes, extended globs and `print` rely on Korn shell syntax and builtins.
- `read -n` with escaped bytes and splitting on mixed whitespace and non-whitespace `IFS`
  delimiters vary across shells. Prefer `IFS= read -r line` for literal lines.
- Set `OPTIND=1` before parsing a new argument list. Shells differ on implicit resets and
  whether a flag without an argument leaves `OPTARG` set to an empty string.
- `hash`, `type` and `command -v` can report different results because dialectsh supplies
  utilities internally. Avoid assuming a utility resolves to an absolute path.
- Shells disagree on the exact failure status for readonly assignments and redirection errors.
  Test for a nonzero status unless the script requires a specific shell.
- A variable containing a newline can span several lines in the output of `set`.
  Filtering the listing by line can lose part of its value.
- Prompt expansion, alias listings and diagnostic wording depend on the shell and invocation mode.

The BusyBox ash compatibility suite compares scripts against Bash in POSIX mode.
Several differences remain relevant when interpreting its results.

- `echo` interprets backslash escapes by default. This also affects tests that display
  glob results, replacement text, here-documents or values from `read`. Use `printf '%s\n'` for literal text.
- Use the Bash frontend for `[[`, process substitution, exponentiation or bases above 36.
- A failed redirection on a simple command generally gives status 2. Bash uses status 1.
  A special builtin can terminate the shell on this error.
- An unmatched double quote inside backticks is a syntax error. Use `$(...)` for command substitution.
- Here-document expansion runs in the calling shell, so assignments persist and a missing
  required parameter can stop the script.
- `type` identifies a function without printing its definition. A failed `.` lookup through
  `PATH` gives status 2. Both affect scripts in the here-document group.
- `${#-}` measures the shell's own option flags. Bash enables different flags by default.
- `readonly` listings use single quotes where Bash prints double quotes.
- Assignments before a redirection-only `exec` do not acquire a persistent export attribute.
- Process names and open descriptors under `/proc` reflect dialectsh's execution model.
  Three descriptor checks also require an external `busybox find`.

- `set -v` does not print input lines as they are read: `dialectsh-sh -c 'set -v; echo y'` prints only `y`.
- The utilities come from toybox, not GNU. They follow POSIX and accept most GNU options, but their output differs
  in places. For example, `ls -lh` and `du -h` round sizes down where GNU rounds up, and `ps aux` works only in the Bash
  frontend (use `ps -ef`). `fmt` fills each line as far as the width allows, where GNU's weighs the line breaks of a
  whole paragraph, so lines can break at other words, and `-g` has no effect. Bundled `sort` compares text
  keys and breaks ties in byte order, even in a UTF-8 locale. With `-g` it reads numbers using the decimal
  point of `LC_NUMERIC`, and with `-M` it reads abbreviated month names in `LC_TIME` (`LC_ALL` overrides both).
  In UTF-8, `-t` takes one character and the default field separator includes Unicode blanks.
  A modifier such as `r` in `-k2,2r` replaces global ordering options
  for that key. Invalid key positions, conflicting sort types on a key and differing values for repeated
  `-t` or `-o` options stop the sort before it writes output. With `-h`, a zero size ignores its suffix.
  In the C locale, `ls -l` shows the month and day with a time for recent files and a year for older files
  (for example, `Sep  9  2001`). Use `ls -l --time-style=iso` for ISO dates.
- At the prompt, job control covers single external commands. Pipelines and in-process utilities cannot be stopped
  with Ctrl-Z. vi keys are not built.
- In-process utilities share the shell's process, so a crash in one ends the whole session.
- Speed differs from dash and bash in both directions: `$(…)` and short pipelines are faster than in bash, while
  startup, shell loops and bulk `grep` and `awk` are slower. `while read` takes a regular file in blocks: over a 100 MB
  file it took 0.77 s against bash's 0.91 s. From a pipe it reads one byte at a time, as POSIX requires. See
  [the measurements](../architecture.md#what-it-costs-and-what-it-saves).
- For a regular source and a new destination, `cp --sparse=always SRC DST` skips all-zero chunks of up to
  64 KiB. It writes the last byte of a trailing hole to establish the file size. Use `--sparse=never`
  to write every byte. The default copier already preserves holes in sparse files.
- Verbose tar creation can print control characters from filenames. Avoid displaying that output directly
  on a terminal for untrusted names. Hardlink errors from tar and corrupt-input errors from bunzip2
  have different wording from BusyBox.

## Bash extensions in sh

Export `DIALECTSH_SH=bash` in the launcher environment to run `sh` and
`dialectsh-sh` with the Bash frontend in POSIX mode. This keeps the invoked
name and enables Bash arrays, `[[ ]]`, brace expansion, `shopt` and
`BASH_VERSION`. It also changes startup files and error handling to Bash's
POSIX rules. A clean environment must set the variable again. Leave it unset
for the usual sh frontend.

## Jobs still running at the end

A script that ends leaves its `&` jobs running, as in other shells. A build with `DSH_EXIT_JOBS=wait`, or
`DIALECTSH_EXIT_JOBS=wait` in the environment, waits for them instead. `disown [-h] [-ar] [job ...]`, bash's
builtin, is in sh too and takes a job off the list. See
[when a script ends with jobs running](../ENVIRONMENT.md#when-a-script-ends-with-jobs-running).

## Scripts on noexec storage

On Linux, dialectsh can interpret readable scripts on a noexec mount when
the applicable execute bit is set. On Android, export `APPU_FILES` with
the absolute app files directory under `/data` or `/mnt/expand` to cover
private storage. The shell checks the opened file and limits interpreter
chains to five steps. It passes `-S` to env for splitting. Plain text runs
in the shell and an empty executable succeeds.

This applies to commands launched by the shell. Programs that launch
their own children still need their own exec support. The fallback stays
off with policy hooks. It checks Unix mode bits and cannot evaluate
extended access ACLs on noexec files.
