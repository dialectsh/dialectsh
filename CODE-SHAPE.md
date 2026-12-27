<!-- SPDX-License-Identifier: MIT -->
# Code shape

How dialectsh's own sources are laid out, and the gate that keeps them that way. Coding agents: read this before you
add or change code under `proto/core/`, `proto/lib/` or `proto/t/`. People: the same rules apply to you.

Why: several files have grown to 2,000-11,000 lines, and some were packed (whole C functions on one line, lines of
300 to 2,600 characters). An agent that edits such a file has to read most of it, about 80,000 tokens for 4,000 dense
lines, which leaves less room for the actual problem and leads to more mistakes. A person can no longer review the
code. The gate stops it from getting worse. The backlog below makes it better, one file at a time.

Comments that cite `spec/NN` mean the language and design specs, which are not in the public repository yet; the comment
itself must say what the code needs a reader to know.

## The gate

    sh proto/t/shape.sh                    # every change; t/check.sh runs it too (suite "shape")
    sh proto/t/shape.sh --against REF      # in CI: the baseline may not be loosened compared with REF
    sh proto/t/shape.sh --verbose          # also lists the generated files it skipped

It checks every `.c`, `.h`, `.lua` and `.sh` file under `proto/core`, `proto/lib` and `proto/t`: in a git work tree
the files git tracks and the new ones it does not ignore, elsewhere (an unpacked tarball) every such file. When git
refuses the tree (a checkout owned by another user: "dubious ownership"), it says so and lists the files with `find`
instead. A file name with a tab, a newline or another control character, and a file it cannot read, are errors
(status 2). Vendored code in `third_party/` is never checked and never reformatted. It needs only `sh` and `awk` (and
`git` when there is one), runs under dash and bash, with gawk, mawk and BusyBox awk, and takes well under a second
(about 0.2 s with gawk, 0.5 s with BusyBox awk, on 730 files). `proto/t/shape-test.sh` runs its scenarios under
every awk it finds (gawk, mawk, nawk, busybox, awk); run it after any change to `shape.sh`.

| Rule | Limit for a new or clean file |
| --- | --- |
| Lines in a file | 1,500 (`core/`, `lib/`); 3,000 (`t/`) |
| Wide lines (over 160 characters) | 1% of the file's lines, at least 2 |
| Longest line | 300 characters |
| Dense C lines (3 or more statements on one line, or a function defined on one line) | 1% of the file's lines, at least 2 |
| Lines ending in a space or tab (`.c`, `.h`, `.lua`) | none |
| Lines indented with a tab (`.c`, `.h`, `.lua`) | none |
| An `SPDX-License-Identifier` line in the first 5 lines | every file (`SPDX-License-Identifier: MIT` for our own) |

Lengths are counted in bytes, so a line of mostly non-ASCII text reaches the limits sooner. A C statement is a `;`
outside comments, strings, character constants and parentheses: `for (i = 0; i < n; i++) x++;` is one, `a = 1; b = 2;
return a + b;` is three. Strings and comments are followed across backslash-newlines and over several lines. A
function defined with its body on one line (`static int f(int x) { g(x); return x; }`) is dense too, except inside a
macro.

Files that broke a rule when the gate began are listed in `proto/t/shape.baseline` with their numbers then: a path
and 4 numbers (lines, wide lines, longest line, dense lines), or 7 when one of the hygiene numbers is not 0 (lines
ending in blanks, tab-indented lines, 1 for a missing SPDX line). The line `# format 2` marks a baseline that knows
the hygiene rules. Any other row (a missing or extra number, a number that is not a plain decimal, a path listed
twice) stops the gate with status 2, and so does a missing baseline: `--init` writes the first one, and only when
there is none.

A baselined file may shrink but not grow. It has a little slack so that a small fix still lands: lines 2% more than
its baseline but at most 40 more, wide and dense lines 2 more, the longest line and the hygiene numbers none. A
file's limit is the larger of the plain limit and its baseline plus the slack, so a baseline never makes a limit
stricter than a clean file's. A feature does not fit in the slack: split the file first.

Generated files are listed in `proto/t/shape.generated`, a path and the generator per row, and skipped. Each one's
first 5 lines must name its generator (as the row says), or the gate fails; a listed file that is missing is an
error. Add a row only for a file a program writes, in a reviewed commit.

Every failure names the file, the first offending line, the rule, the number and the limit, and says how to fix it.
The baseline is named only when it raised the limit:

    FAIL proto/lib/rt/bash.lua:4182: lines 4300, limit 4181 (baseline 4141 + 40 slack). Split the file by topic ...
    FAIL proto/lib/x.lua:12: lines over 160 characters 3, limit 2 (1% of 150 lines, at least 2). Wrap the lines ...

### The baseline only goes down

- Never edit `shape.baseline` by hand, and never raise a number in it. `--against` fails if a number went up or a
  file was added, in the committed baseline or in the work tree's.
- When a baselined file shrinks, run `sh proto/t/shape.sh --update` and commit the lower numbers with the change.
  `--update` never raises anything and drops the files that now meet the plain limits. It writes only when the check
  otherwise passes, through a temporary file renamed into place. The plain check prints a note only when an update
  would matter: a file can leave the baseline, or a number above its plain limit went down.
- `--against REF` compares numbers as numbers. It fails when REF has a baseline and HEAD or the work tree has none.
  Against a REF from before `# format 2`, only the first 4 numbers are compared, and a new row is admitted only if
  those 4 are within the plain limits (it is there for the newer rules alone).
- A new file never goes into the baseline. It meets the limits from the start.
- If a limit is wrong for a real reason, change the limit at the top of `shape.sh` in its own commit, say why, and
  let a person approve it.

## Meeting the limits

Split, do not pack. Joining lines, dropping line breaks or shortening names to get under a limit is the opposite of
the goal, and the wide-line and dense-line rules catch most of it.

**Lua (`proto/lib`).** A release build embeds every `.lua` file under `lib/` (`core/embed.lst` has the one row
`lib`; `exclude` rows leave out development-only files), so a new file needs no build change. It must be
tracked by git before a release build in a work tree, which refuses an untracked `.lua` file. Make the new file a
module that returns a table:

    -- SPDX-License-Identifier: MIT
    -- rt/bash_arrays.lua: bash arrays, indexed and associative, ${a[@]}, declare -a/-A. MIT
    local N = R.need("value")
    local M = {}
    function M.elem(S, n, ix)
      ...
    end
    return M

Load it where the code was: `R.need("bash_arrays")` for `lib/rt/bash_arrays.lua`, `R.pure("name")` for
`lib/pure/name.lua` (both are in `lib/runtime.lua`; `R.need` loads a module once and keeps its table). Copy the
functions that are called in hot loops into locals at the top of the caller (`local elem = A.elem`). Then a call
into another file costs no more than a call inside the same one. Split by topic: a group of builtins, one subsystem
(arrays, traps, completion, history), a table of data. Never split into `part1`, `part2`.

**C (`proto/core`).** A new `.c` file must be added to one of the compile loops in `proto/build.sh`: `for f in vp
applets tz pmatch compat` for the runtime, `for f in mods acct mod_pcre ...` for the modules. The link step takes
every object in the build directory, so the loop is the only change. Functions that were `static` and are now shared
go into an internal header with a prefix of their module (`core/mod_fs.h` and its `dfs_` names, from the split of
`mod_fs.c` into `mod_fs.c` and `mod_fs_held.c`; for `vp.c` make one such as `core/vp_int.h`), not into `vp.h`, the
interface that the bundled C applets see (through `core/vpshim.h`). `core/gate.lua` runs at the end of every build: it rejects writable process-wide data and imports
that act on process-wide state (`exit`, `signal`, `setenv`, `stdout` ...) in the bundled applets (awk, toybox) and
libraries, and the C library's own `regcomp`/`regexec` in every object. A file moved out of `vp.c` is compiled with
the same flags, so it keeps passing.

**One line, one statement.** In C, the body of an `if`, `for` or `while` goes on its own lines, and a function
starts on its own line. In Lua, a function longer than one short expression gets its own lines. Long error messages
may run over two source lines.

## How to work on it

- **Moves are not changes.** A commit that moves code to a new file changes nothing else, and its message says so.
  Behaviour changes go in their own commits.
- **One file per commit**, or one split per commit. Keep it small enough to review.
- **Run `sh t/check.sh build/dialectsh` (in `proto/`) before and after.** It must pass the same way both times. For
  C that was only reformatted, compare the object code too (below).
- Do not touch `third_party/`. Do not rename public functions or `R.*` entry points while splitting.
- Fix a comment's stale file name when you see one.

### Reformatting C safely

Done: every file in `proto/core` and the C files of `proto/t` were formatted with clang-format 21.1.8, with the
objects compared as below. Use the same config, `proto/core/.clang-format`, for any new or reformatted C file:

    BasedOnStyle: LLVM
    ColumnLimit: 120
    IndentWidth: 2
    AllowShortFunctionsOnASingleLine: None
    AllowShortBlocksOnASingleLine: Never
    AllowShortIfStatementsOnASingleLine: Never
    AllowShortLoopsOnASingleLine: false
    SortIncludes: Never
    BreakStringLiterals: false

Reformatting must not change the program. Build the file with the same flags before and after (`build.sh`'s
runtime loop, above), strip debug information (`objcopy --strip-debug a.o`) and compare the two with `cmp`. They
should be identical, except where the code uses `__LINE__` (as `assert` does). Look at those differences by hand.
Commit the reformat on its own. `BreakStringLiterals: false` keeps a string literal whole: a split literal is a
token change, and a message stays greppable.

## Backlog, in order

Measured after the clang-format pass; `proto/t/shape.baseline` has the numbers for every file (192 of the
727 checked files in the development tree). The C files are no longer dense: what is left is length.

1. **A quick sweep.** Done: `core/mod_fs.c` (1,672 lines: the methods of a held path moved to `mod_fs_held.c`),
   clang-format of the small dense C files, and `lib/rt/vconfig.lua`'s 6,940-byte line (nu's default config,
   parsed by `from nuon`, which ignores the layout, now pretty-printed).
2. **`core/vp.c`** (6,277 lines, once 10,948): the thread, signal and futex core, the most dangerous code and the
   hardest to review. Moved out so far, with the internal headers `core/vp_int.h` and `core/vp_strand.h`: heap
   accounting, owned resources, the child environment, stdio, opening and file queries, the pool of Lua states, the
   byte form of a strand, its result, the runtime's own anonymous files, and the limits and the hand-over of a launch.
   Left, along its `// ----------` seams: the strand table, the strand count, the Lua API, the process strands.
3. **The dsh language**. Done. The runtime parts live in `lib/rt/` and the shared script library in `lib/pure/`.
   `lib/fe_dsh.lua` loads the parser, resolver and emitter from `lib/dsh/` through the frontend's `require`.
   Each module receives the locals it uses for one compilation.
4. **The bash runtime**: `lib/rt/bash_b.lua` (4,158 lines) and `lib/rt/bash.lua` (4,141). Split by builtin group and
   by subsystem, starting with history, then variables and arrays, expansion, traps and jobs, completion.
5. **`lib/rt/vcmds.lua`** (4,076), then **`lib/rt/jq.lua`** (3,996). Split by command group and by jq builtin
   group.
6. **The rest over 1,500 lines**: `lib/nu/parser.lua` (3,151), `lib/rt/zsh.lua` (2,335), `lib/bash/parse.lua`
   (2,037), `lib/rt/make.lua` (1,836), and the rest of the baseline.

Each item ends with `sh proto/t/shape.sh --update` and the lower numbers committed.

## What the gate cannot see

Ask for these in review, and now and then ask for a structure review as a task of its own ("what would you split,
and why?"):

- Functions longer than about 80 lines, or doing several unrelated things.
- Names of one or two letters outside short loops and small helpers.
- Comments that repeat the code instead of saying why, and comments that cite files that do not exist.
- The same logic copied into several frontends instead of shared in `lib/pure/` or `lib/runtime.lua`.

## Policy gaps and merging

A gap in the policy hooks or in `--untrusted` is an ordinary bug (`SECURITY.md`): it gets an issue, and a fix when its
file is next changed. It needs no private report, attack round or second reviewer by itself. It blocks a merge only
when the change **introduces** it and it is one of these four:

1. A command starts without an `exec` event (the exec cases of the development tree's `proto/t/policy.sh`, which is not published).
2. A utility is missing from the shared guard (`proto/lib/rt/cmdguard.lua`) or from `proto/t/policy-writers.tab`
   (`proto/t/policy-writers.sh` checks both).
3. A refused operation loses data: a file that existed before the command is gone, shorter or changed after a utility
   was refused. A redirection does not count: it opens its file before the command is asked about, as documented.
4. The policy is not in force: a broken policy file or a failing hook allows instead of refusing, or dialectsh's own
   child (a nested dialectsh, also behind `env -i`) runs without the policy.

Whether a change introduces a gap is decided by cases, not by argument: a case that passes on main and fails or is
gone on the branch. A gap of the four kinds that is found on main gets an issue and a normal fix; it does not stop main.

Two things are not policy gaps and always block a merge: a script value that becomes command text or code, and memory
corruption from an input file or network data.

## Publishing

`sh proto/t/shape.sh --public [RANGE]` checks what would be published:

- References to paths that exist only in the development tree (`PRIVATE_RE` at the top of the script: the spec
  directory followed by a number, and the experiment, note, review and to-do directories) in the files the release
  export ships, or with `--tree DIR` in an export directory. They are listed and counted, not failed, because the
  sources cite the unpublished specs a few hundred times (the README says that the specs are not published yet);
  `--strict` fails on them.
- Assistant trailers in the commits of `RANGE`, read only in a message's trailer block (its last paragraph; a
  "Generated with" line may stand in the paragraph before it): a session link, a co-author line that names an AI
  coding assistant, a "Generated with" line (the list is in `shape.sh`'s `public_check`). The same words in a
  message's body pass. The commits are those of `RANGE` (such as
  `origin/main..HEAD`), of this repository or, with `--tree DIR`, of DIR. These fail. Published history is never
  rewritten: a new commit without them is the fix. The gate never checks another repository: dialectsh-tests checks
  its own commits (`python3 -I tools/check-commits.py` in that repository).

## Wiring

- `proto/t/check.sh` runs the gate as the suite `shape` and `proto/t/shape-test.sh` (the gate's own tests, under
  every awk installed, a few seconds) as the suite `shape-test`; the Alpine CI jobs thus test it under BusyBox awk.
- `.github/workflows/ci.yml` has a job `shape` that needs no build. It runs `--against` the push's previous head
  (`github.event.before`) or the pull request's base; on a first push (an all-zero `before`), a manual run, or a base
  the clone lacks, it runs the plain check. It then runs `shape-test.sh` under the runner's awks.
- The host-fallback gate (`proto/t/fallback.sh`, `proto/t/fallback.allow`). A built-in utility hands a call it does
  not support (an option toybox's option string lacks, a `R.accepts` predicate that says no, `grep` with a GNU-only
  BRE, `ps` columns, `comm`/`join`/`sort`/`uniq` under a collating locale in Bash mode) to the host's program of the
  same name (`R.nohost`/`R.fbgate` in `lib/runtime.lua`). That makes a test pass on a GNU host and fail on Alpine.
  `t/check.sh` exports `DSH_NOFALLBACK=1` for every suite: an unlisted hand-over fails with status 2 and names the
  command and the option, and `DSH_FALLBACK_LOG` collects them. The last suite, `fallback`, checks the allowlist's form,
  tests the gate, and fails on any refusal in the log, even one a test did not report. Every entry in `fallback.allow`
  is a known gap with its reason and follow-up (`NAME PATTERN # reason`). Like the baseline, it only shrinks: the CI
  job `shape` runs `fallback.sh --against` the base commit, and an added entry fails. To fix a gap, implement the
  option in the built-in, or make it a clear error, and then delete its entry. `fallback.sh --unused LOG` lists
  entries that no run used. To check other suites by hand, run them with `DSH_NOFALLBACK=1
  DSH_FALLBACK_ALLOW=$PWD/t/fallback.allow` (in the development tree: regress, bash).
