# bash

**Status: experimental.** `dialectsh-bash` runs GNU bash 5.3 scripts.

```console
$ dialectsh-bash script.sh args
$ dialectsh-bash -c 'declare -A m=([x]=1 [y]=2); echo "${#m[@]} keys, BASH_VERSION=$BASH_VERSION"'
2 keys, BASH_VERSION=5.3.0(1)-release
$ dialectsh-bash --version | head -n 1
dialectsh 0.1.6 (GNU bash 5.3 compatible)
```

A link named `bash` runs the same mode, and so does `dialectsh --dialect bash`. `BASH_VERSION` and `BASH_VERSINFO`
keep bash's values, so scripts that test them still work. `DIALECTSH_VERSION` is always set, so a script can tell
which shell it is in.

`dialectsh-bash --dump TEXT` prints the compiled Lua without running the script. Omitting `TEXT` is a usage
error (status 2), even when standard input contains a script.
The output lists Lua chunks in source order. Each chunk has its own top-level `return`, so loading a
multi-chunk dump in one call to Lua's `load` gives a syntax error at the next `return`.

To compare a directory of scripts without executing them, run `python3 t/bash/corpus.py DIRECTORY` from
`proto/` after a development build. It compares the exit statuses of `bash -n` and `build/dsh --dialect bash -n`
with a ten-second timeout per invocation. For each file dialectsh accepts, the test loads the Lua chunks
from `fe.units` individually and reports failures to load the combined dump separately. Reading the source
from a file also covers scripts too large to pass as a single `--dump` argument.

## What works

The bash language beyond POSIX:

- indexed and associative arrays, namerefs, `local`, `declare` and its attributes;
- `[[ ]]` with `=~` and `BASH_REMATCH`, `extglob`, brace expansion;
- process substitution, `coproc` (including `n=$(wc -l <&"${COPROC[0]}")`), `mapfile`, `printf -v`;
- `trap` with `DEBUG`, `ERR` and `RETURN`, `set -euo pipefail`, `PIPESTATUS`, `xtrace`, the `FUNCNAME` and
  `BASH_SOURCE` frames. A `CHLD` trap can run commands without triggering itself recursively
  or replacing the interrupted pipeline's `PIPESTATUS`. When a foreground external command
  finishes, its `CHLD` trap sees the command's exit status in `$?`. For `! command`, the trap sees
  the negated status in `$?` and the command's original status in `PIPESTATUS[0]`.
  A background job's `CHLD` trap during `wait` sees the status from before `wait`, even with `! wait`.
- bash's error messages.

If a rename removes the logical path to the working directory, a relative `cd` in the default
bash mode can still enter a subdirectory from the open working directory and update `PWD`.

A background pipeline inherits standard input. Without job control, a single background command
normally reads from `/dev/null` after expanding its arguments and prefix assignments. These expansions
see the inherited input even when a `DEBUG` trap runs first. When a background brace group or loop
redirects its own input, a single background command started inside it normally reads from `/dev/null`.
This also holds when `time` or `!` precedes the group or loop.
A standalone `{ ...; } >log &` or `( ... ) >log &` keeps the job's redirections in effect for its
`EXIT` trap. Redirections inside the group still end with the command they apply to.

In `producer | { ...; } &`, the final group runs in the job process,
so a signal sent to `$!` reaches traps set by that group. With `pipefail`, `wait "$!"` reports the
rightmost failure even when the group ends with `exec`. The group's `EXIT` trap does not run when it
ends normally; a `( )` as the final stage does run its own. Descriptors the group saved from its input are
closed when it ends, so the producer does not block on them.

Command and process substitutions in background jobs run their full command lists. Each simultaneous
process substitution gets a separate descriptor. If no descriptor is available, expansion fails.

A script starting with `#!/bin/bash -l` runs as a login shell. If dialectsh rejects a shebang option,
the script returns a nonzero status to its caller before running its body.
Use LF line endings. In a CRLF `#!/bin/bash` line the carriage return belongs to the interpreter name.
Linux passes the text after the interpreter as one argument. Use `#!/usr/bin/env -S bash -e`
to split it. Without `-S`, `env` looks for a program named `bash -e`.

When a sourced file returns a nonzero status with `return`, the caller's `ERR` trap sees that status
in `$?` and the `source` or `.` command in `BASH_COMMAND`.

`read` ignores positive timeouts from `-t` or `TMOUT` on regular files. `read -t 0` checks for input
without consuming it.

On a seekable regular file, `mapfile -n 5000 rows` reads in blocks and leaves the next row for the next
read. With a callback (`-C`), it reads one line at a time so the callback can read from the same input.

A pathname pattern ending in `/`, such as `*/build/`, matches only directories,
including symbolic links to directories. Each match keeps the trailing slash.
The same rule applies to `compgen -G '*/build/'`.

With `shopt -s globstar`, `GLOBIGNORE=src` excludes `src` itself from the results of `**`.
It still lets `**/*.c` find `src/main.c`. Use `GLOBIGNORE='src/*'` to exclude paths under `src`.

At a terminal, running `bash --noprofile --norc` or `sh` from the interactive prompt opens another
interactive shell. A script file or `-c` command still runs in batch mode by default.
Interactive bash uses dialectsh's line editor with a subset of readline's Emacs keys. It supports
`PS1`, `PS2` and `PROMPT_COMMAND`, and keeps bash's history list and file.
If `HISTTIMEFORMAT` is set and the file starts with a `#<seconds>` timestamp, each timestamp starts a new
entry. Recall and `HISTFILESIZE` keep the lines of a multiline entry together. If `history -r` cannot open
or read the file, it returns status 1 and the prompt remains usable. In a noninteractive shell,
`history -r` reads each nonempty command line separately unless the script itself assigns
`HISTTIMEFORMAT`. A command-local assignment such as `HISTTIMEFORMAT="%F " history -r hist`
also groups entries. Inheriting the variable alone leaves the lines separate.

`history -a [file]` counts unsaved entries and appends that many entries from the end of the current list.
Append before importing with `history -r`. In a script with one pending entry, importing a file containing
`echo imported` and then appending to it leaves two copies of `echo imported` in the file.

`history -w [file]` writes the whole list. It follows symbolic links, preserving the link even if the
target cannot be created. It replaces regular files by rename and writes directly to a named pipe.
Writing a copy to another file leaves entries pending for the normal save to `HISTFILE` at exit.
Neither `-a` nor `-w` trims the file to `HISTFILESIZE`. That limit applies when the shell loads and saves `HISTFILE`.

`history -c` clears the list and restarts numbering at 1, even after `HISTSIZE` has dropped older entries.
In a bracketed paste, complete commands on different lines get separate history entries,
even with a comment or blank line between them.
Lines that continue a command stay together, including here-document bodies.

With history expansion on (`set -H`), `!1:s/old/new version/:p` previews a substitution without running
the command. Later commands in the same paste still run. A missing match or an unknown modifier
stops expansion. Use `:q` to quote the selected text
as one shell word. If entry 1 contains `foo`, both `!1:gs/foo/bar/` and a subsequent `!1:gs//baz/` replace every `foo`.
An empty search without a previous substitution is an error.

History expansion leaves here-document bodies and single-quoted text intact across input lines and
respects single quotes inside `$(...)` until the matching `)`. A `case` pattern's closing `)` can end
that quote context early. For example, after `echo prior`, the command
`echo "$(case x in x) echo '!!';; esac)"` prints `echo prior`.
With `interactive_comments` on, expansion skips comments through
the end of the line. The `!` in `echo Done!; echo after` is literal. The `!` in `${!name}` and
`${!array[@]}` belongs to parameter expansion.

With job control, Ctrl-Z stops a single foreground command such as `cat >notes` or `grep -P hi >one` that reads from the terminal.
This includes executable shell scripts such as `./ask` with a `#!/bin/sh` line. Scripts held open
for an execution policy run in-process and cannot be stopped with Ctrl-Z.
A reader resumed with `bg` stops again when it tries to read from the terminal.
The most recently stopped job gets `+` in `jobs` and is the default for `fg` and `bg`.
The listing includes output redirections so you can distinguish `grep hi >one` from `grep hi >two`.
Ctrl-C during `wait %1` returns status 130 and leaves the background jobs running.

A script that ends leaves its jobs running, as in bash, unless dialectsh was built or run to
[wait for them](../ENVIRONMENT.md#when-a-script-ends-with-jobs-running).

Ctrl-E moves to the end of the line without accepting a suggestion. At the end of the line, press Right,
End or Ctrl-F to accept it. Moving the cursor in a recalled command keeps your draft available with Down
or Ctrl-N. `Alt-.` and `Alt-_` use the same word boundaries as history expansion, so `Q1\ report.txt` and
`$(echo filename)` each stay together.
At each new prompt these keys start with the latest history entry. Press again to go back through earlier entries.

Alt-# prefixes each line with `#` and accepts the input immediately. With `interactive_comments` on,
this comments out a command at a fresh prompt. Alt-t transposes words. Ctrl-Space sets the mark,
which starts at the beginning of the line. Ctrl-X Ctrl-X exchanges the cursor and mark.
Ctrl-O accepts the current line. After a history recall, including reverse search or an edited recall, it brings up
the following entry at the next prompt, or repeats the newest entry with your edits if you recalled that one.
This also works when adding the command evicts the recalled entry under `HISTSIZE=1`. Numeric arguments, keyboard
macros, yank-pop and edit-and-execute-command have no bindings.

Tab completion keeps `!` literal in filenames even if you started the name with a double quote. The editor
preserves the terminal's echo setting across prompts and on exit. Changes made in line mode with
`stty echo` or `stty -echo` persist. With echo off, the prompt stays visible and the editor hides
the input, suggestions and menus. History settings still apply.

## Measured

281 differential cases, written by this project. Each one runs under GNU bash 5.3 and under dialectsh-bash, and
stdout, stderr, the exit status and the files left behind must all match. With the 0.1.2 release build on openSUSE
Tumbleweed, in the compatibility repository's sandbox, 272 of the 281 match the recorded results of bash. Six of the
9 others print process ids or depend on a process limit, which the sandbox changes; three depend on the locale or on
tools of the machine (`sort` keys, multibyte utilities, `xxd`).

bash's own test suite runs too: the 83 `run-*` drivers of bash 5.2.37's `tests/` directory, each run with dialectsh
as the shell under test and compared with the same driver under the reference bash. 67 of the 83 match (0.1.0: 46).
The 16 others use features dialectsh-bash does not implement, or print what differs from one machine to the next.

Neither suite says that a bash script picked at random will run.

Both suites are in the compatibility repository,
[dialectsh/dialectsh-tests](https://github.com/dialectsh/dialectsh-tests) (`bash-cases` and `bash-upstream`), whose
`KNOWN.md` explains each failure that is not a dialectsh gap. CI runs them on every push (`ci/compat.sh`).

## Refused

These stop with a message rather than doing something different:

- loadable builtins (`enable -f`);
- `history -p` (history expansion, including `^old^new^`) and `history -n`. The `-p` operation fails
  before printing any arguments, even plain text.
- `bind -x` and key macros such as `bind 'Control-o: "echo hello"'` in interactive shells.
  This includes key sequences containing an escaped quote, such as `bind '"\C-x\"": "hello"'`.
  Other `bind` settings have no effect.
- `suspend` at a terminal.
- a word whose brace expansion makes more than 100,000,000 words, such as `echo {1..1000000000}`. The script stops
  before its first command when the word is in its text, else at the command. A `for` over one range,
  `for i in {1..1000000000}`, has no such limit: it takes the numbers one by one.

```console
$ dialectsh-bash -r -c 'cd /'
dialectsh-bash: line 1: cd: restricted
```

## Known differences

- At a terminal, programmable completion (`complete -F` and the like at the prompt) is not built.
  Use `set -o vi` or `set editing-mode vi` in INPUTRC or `~/.inputrc` for basic vi keys including Esc, b and cw.
  Application blocks such as `$if bash` apply to the named application. Use `set -o emacs` to switch back.
  `read` ignores `-e`, `-E` and the initial text supplied with `-i`.
- The utilities are dialectsh's own (from toybox), not GNU coreutils. See [sh](sh.md#known-differences).
- `$$` is the single dialectsh process and `$PPID` its parent, because subshells are threads, not forks.
- In Bats, interrupting a background test suite with Ctrl-C can leave the test running until its timeout
  and prevent file teardown. Large suites that repeatedly launch Bash can also exceed an outer time limit.
- With `shopt -s assoc_expand_once`, `command declare m[$k]=v`, with `$k` not in quotes, takes the key as it stands; so do
  `builtin declare`, `"declare"` and `$c m[$k]=v` with `c=declare`. Bash expands the key a second time there and runs a
  `$(command)` in it. For the same reason `command declare a[b[$i]]=v` is refused: write `declare "a[b[$i]]=v"`.
- Without that option, `\unset m[$k]`, `"unset" m[$k]` and `$c m[$k]` with `c=unset`, also behind `command`, take the key
  as it stands, as a plain `unset m[$k]` does. Bash expands the key a second time when `unset` is not written plainly.
- `OSTYPE` is `linux-gnu`. Some Bash builds report `linux`, which also affects skip messages in test logs.

### Restricted invocation

`set -r`, `-r` and `--restricted` implement a subset of Bash restrictions. They set
`restricted_shell`, mark PATH, SHELL, ENV, BASH_ENV and HISTFILE readonly,
and reject ordinary directory changes, exec, output file redirections and
commands containing a slash. This is for script compatibility only. It
does not confine commands or provide a security boundary.
