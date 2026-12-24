# make

**Status: experimental.** `dialectsh-make` runs Makefiles written for GNU make 4.4.1.

```console
$ dialectsh-make [options] [goals] [NAME=value]
$ dialectsh --dialect make -f FILE [goals] [NAME=value]
$ dialectsh-make --version | head -n 1
dialectsh 0.1.5 (GNU make 4.4.1 compatible)
```

A link named `make` runs the same mode, and so does `dialectsh --dialect make`. `MAKE_VERSION` stays `4.4.1`.
The default `SHELL`, `/bin/sh` and `/usr/bin/sh` are dispatched as bare `sh` through `PATH` lookup.
When the first match is the system sh or a link to dialectsh, recipes use dialectsh's sh in-process.
A non-system `sh` earlier on `PATH` runs externally.
A different `SHELL` selects the program to run and can include arguments, as in `SHELL := /usr/bin/env bash`.
Single quotes and backslashes group words in `SHELL`. Double quotes are literal. The arguments precede
`.SHELLFLAGS`. Inside a dialectsh script, a
`make { … }` block adds rules to the script's tasks (see the [tour](../tour.md#tasks)).

## What works

GNU make's language and behaviour:

- every assignment flavour, and target- and pattern-specific variables (except `:::=` in a target-specific
  variable, which is refused). When `undefine` removes an inherited variable, it also removes
  the value from the environment of recipes and `$(shell …)`.
  A separate `export NAME` exports target and pattern values to prerequisites too;
  an explicit target `unexport` still wins.
  Exporting an undefined name defines an empty file variable, so `?=` leaves it empty.
  A successful `undefine` clears its named export flag; later target values need a new export.
- all of GNU's functions except `guile`, and conditionals;
- `include`, with remaking of makefiles and a limit of 128 nested includes. Make updates
  included makefiles before checking the goals, even under `-n` or `-q`. An explicit
  makefile goal keeps `-n` or `-q` for its dependency tree: only `+` and `$(MAKE)` lines
  run, and `-n` prints the ordinary recipe lines. If it is first needed as a prerequisite
  while remaking another makefile, ordinary recipe lines run too.
- `-L` or `--check-symlink-times` counts the newest timestamp in a chain of symbolic links.
- `-d` enables all debug categories. `--debug` selects basic messages. `--debug=b,j`, for example,
  reports rebuild decisions and job starts. The other categories are `v` (verbose), `m` (makefiles),
  `i` (implicit rules), `p` (print recipes), `w` (why), `a` (all) and `n` (reset). These report
  dialectsh's own build decisions and jobs. GNU make prints more details, including child addresses.
- `--trace` prints the recipe location, target and reason for rebuilding, then echoes even quiet commands.
- `--shuffle` changes goal and prerequisite execution order while preserving automatic variables.
  Use `reverse`, `none`, `identity`, `random` or an integer seed. Seeded order is reproducible
  within dialectsh and can differ from GNU make.
- With `-j`, `-l LIMIT` checks the one-minute load in `/proc/loadavg` before starting
  additional jobs. If the file is unavailable, the job count alone limits concurrency.
- With `-f -`, make saves standard input for reuse if it restarts after rebuilding
  an included file. It uses `MAKE_TMPDIR`, then `TMPDIR`, then `/tmp` and checks
  the file identity before cleanup.
- Files listed in `MAKEFILES` load before the main file. Their rules and those of their
  includes do not select the default goal. `.INCLUDE_DIRS` shows the search path.
  Use `-I-` to clear earlier directories and disable the standard include directories.
- Wildcards in targets and prerequisites, pattern, static-pattern, suffix, grouped and double-colon rules.
  Use `program: .EXTRA_PREREQS = compiler` to rebuild when the compiler changes while
  keeping it out of `$^` and the other automatic variables. A global setting applies to
  all targets except the extra prerequisites themselves.
- Archive rules accept lists such as `lib.a(a.o b.o)` and member wildcards such as `lib.a(*.o)`.
  In a member recipe, `$@` is the archive and `$%` is the member. The built-in `(%)` rule uses
  `$(AR) $(ARFLAGS)`. Member timestamps have one-second resolution.
- Library prerequisites such as `-lfoo` use `.LIBPATTERNS` (normally `lib%.so lib%.a`).
- `-W FILE` treats a file as new. Combine it with `-n` to preview a rebuild.
  `--warn-undefined-variables` reports references to undefined variables.
  Recursive makes inherit `--eval` through `MAKEFLAGS`.
- GNU's built-in rules and variables for C, C++, assembler, yacc, lex and shell scripts (`$(CC)`, `COMPILE.c`,
  `LINK.o`, `.c.o`, …). GNU's built-in rules for other languages and tools (Fortran, Pascal, TeX, Texinfo, …)
  are not there;
- `vpath` and the special targets (`.PHONY`, `.ONESHELL`, `.SECONDEXPANSION`, `.WAIT`, `.NOTPARALLEL`, …).
  With `.SECONDEXPANSION`, make expands deferred prerequisites of an explicit rule when it first
  needs the target. In a parallel build, `.WAIT` and `.NOTPARALLEL: target` delay the later
  prerequisites and their dependencies, including the search for implicit rules.
  Each double-colon rule applies its own `.WAIT` barriers. Pattern rules apply `.WAIT` to the names produced
  by stem substitution.
  A `.WAIT` after `|` also waits for the normal prerequisites before `|`.
  A `.WAIT` before `|` affects order-only prerequisites only if it also orders a later normal prerequisite.
  A trailing `.WAIT` leaves any earlier effective barrier in force.
  A repeated prerequisite can start at its first occurrence.
  A shared dependency can still run through another path.
- `-O` or `--output-sync=target` groups output by target. Use `-Oline` for one recipe line
  at a time, `-Orecurse` to group entire recursive calls, and `-Onone` to disable grouping.
  For target and line mode, recursive makes share a mutex through `MAKEFLAGS`.
- `-j`, with GNU make 4.4's FIFO jobserver for recursive make. Use `--jobserver-style=pipe`
  for anonymous pipes. Only recipes marked recursive with `+`, `$(MAKE)` or `${MAKE}`
  inherit the pipe descriptors. One running recipe at a time
  inherits standard input. Other concurrent recipes get EOF unless they redirect their input.
  Command-line `:=`, `::=`, `:::=` and `!=` evaluate in the caller's directory, even with `-C`.
  For a relative invocation such as `./tools/make`, `$(MAKE)` keeps the absolute path to the
  link from the caller's directory, so recursive calls still work after `-C`.
  Compiler defaults such as `CC=cc` apply after the command-line assignments.
  Each variable passes down once with its final value, including any command-line `+=` additions.
  Recursive makes preserve dollar signs even when appending with `+=` to an assignment such as `'LDFLAGS=-Wl,-rpath,$$ORIGIN'`.
- `-n -q -t -k -B -C -f -s -i -e -r -R`;
- GNU's messages.

`$(file >NAME,TEXT)` and `$(file >>NAME,TEXT)` expand `TEXT` before opening `NAME` for writing.
The expansion can read the old contents with `$(file <NAME)`. If expansion fails, the outer
`file` call leaves the destination untouched. A missing input file expands to empty text.
Other open or read errors stop expansion, as do write and close errors. A failed write can
leave partial output in the file being written.

## Measured

- 108 differential cases, written by this project, each run under GNU make 4.4.1 and dialectsh-make. stdout, stderr
  and the exit status must match, and all 108 do (development build of 0.1.2, openSUSE Tumbleweed host). Command, from
  the harness directory: `sh t/make/diff.sh build`.
- GNU make's own test suite: 131 of its 136 scripts match GNU make 4.4.1.
- Lua, LPeg, zlib, zstd and onetrue-awk build from their own Makefiles as with GNU make.

The harness is not in this repository; it is in the compatibility repository, [dialectsh/dialectsh-tests](https://github.com/dialectsh/dialectsh-tests).

## Refused

These fail with a message that starts `unsupported:`; they are never approximated:

- `load` and `guile`;
- `.RECIPEPREFIX` set from a variable reference;
- `:::=` in a target-specific variable;
- Unsupported options include `-p -o`.

```console
$ dialectsh-make --print-data-base
dialectsh-make: unsupported: the option --print-data-base: GNU make has it, dialectsh-make does not; for the value of a variable, use: --eval='show: ; @echo $(NAME)' show
```

## Known differences

- `$(file …)` writes directly. A write error that GNU make reports at `close` after buffering
  may be reported at `write` here.
- When shell lookup selects dialectsh's sh, a shell error reads like dash's (`/bin/sh: 1: X: not found`) instead of bash's
  wording, and `$$PPID` is not make's process.
- The `rm` line for intermediate files uses GNU make’s initial hash table order.
  Collisions and table growth can change the order. `.VARIABLES` is sorted.
- `$(intcmp)` compares two negative numbers by their value. GNU make 4.4.1 compares them backwards.
- Archive lookup supports ordinary Unix ar files, including GNU and BSD long names.
  Thin archives and GNU make plugins are unsupported.
- An interrupted make ends the running recipes, waits for them and then deletes their targets. GNU make waits for a
  recipe that did not get the signal itself. After SIGQUIT the status is that of the signal, not 1. A member of a target
  group that the recipe had not changed yet stays.
- Included makefiles can be rebuilt in parallel within groups of required or optional files.
  Under `-n`, `-q` or `-t`, makefile updates still run serially.
- External commands cannot send signals to the virtual parent PID seen by a recipe shell.
- Secondary expansion can visit prerequisites in a different order when rules mix
  order-only dependencies, implicit chains or double-colon recipes. This can affect
  side effects such as `$(info ...)` and the order in which recipes run.
- The CLI has its own help, version, debug and restart diagnostics.
- Backslash continuations can differ in whitespace handling under `.POSIX` and with
  embedded carriage returns.
