# How dialectsh works

dialectsh is one process that runs many shell languages. This page explains the ideas behind it: how a shell can
do most of its work without `fork`, how the work is split between C and Lua, how each language becomes Lua, where the hooks sit,
and what the design costs. It describes 0.1, a research prototype for Linux x86_64. The parts marked "not built"
are design only.

The examples assume the build directory is on `PATH` (see the [README](../README.md)).

## The idea in one paragraph

A classic shell forks for every subshell, every pipeline stage and every `$(…)`, and forks and execs for every
utility. dialectsh does the same work **in one process, on native threads**. A subshell is a thread with its own
file descriptor table and working directory. A utility such as `grep` or `awk` is C code running on a thread of its
own. Some work is still done by real child processes: programs dialectsh does not ship (git, a compiler, an editor),
background jobs started with `&`, utilities not yet cleared to run as threads, and the work of the fallback and
isolation modes. Every language but jq, from POSIX sh to Makefiles, is compiled to Lua (jq is an interpreter written
in Lua), and all of them run on one runtime, so the same machinery serves all of them.

## Four ways to run something

The code, its `--dump` output and the rest of this page use four names. Two of them are dialectsh's own: a
**strand** is a thread that plays the part of a forked shell, and an **applet** is a bundled utility running as a
thread.

| Kind | What it is | Stands in for | What it isolates |
| --- | --- | --- | --- |
| **Fiber** | a Lua coroutine inside a strand | nothing; used for value pipelines and async tasks | nothing: it shares all state |
| **Strand** | an OS thread with a private fd table, cwd and umask, and its own Lua state holding a copy of the shell state | `fork()` of the shell, where the shell waits for the result: subshell, pipeline stage, `$(…)` | state, descriptors, cwd; **not** memory |
| **Applet** | a fresh OS thread with a private fd table and cwd, running a C `main`-style function | `fork` + `exec` of a vetted utility | descriptors, cwd, its globals (made thread-local); its heap is tracked, not protected; **not** memory or crashes |
| **Child** | a real process | external programs, `&` jobs, and utilities not yet cleared to run as threads | its address space; it runs as the same user, with the same file access |

Starting a thread is much cheaper than starting a process, and that is where the design gains. The measurements
are in [What it costs and what it saves](#what-it-costs-and-what-it-saves).

You can see the model at work: `DSH_STATS=1` prints what a run started.

```console
$ DSH_STATS=1 dialectsh --dialect sh -c 'x=$(echo hi | tr a-z A-Z); (cd /tmp; echo "$x in $PWD"); echo "back in ${PWD##*/}"'
HI in /tmp
back in demo
[stats] children=0 strands=4 applets=1
```

The subshell changed its directory and the main shell's did not move, with no child process: the `$(…)`, the two
pipeline stages and the `( )` were strands, and `tr` was an applet (`echo` is a shell builtin). The counters record
how work was dispatched. In Bash mode, `sleep 0.01 & wait "$!"` reports `children=1 strands=0 applets=0`
for a direct launch. With a shell group, `{ sleep 0.01; } & wait "$!"` reports `children=0 strands=1 applets=0`.
A strand that falls back to a process (see "Without `unshare`" below) also counts as a strand.
A process trace (`strace -f`) shows the processes started.

### Strands: fork semantics from the kernel

The trick that makes threads behave like forked shells is `unshare(CLONE_FS | CLONE_FILES)`. Called on a new
thread, it gives that thread **its own copy of the file descriptor table** and its own working directory and umask,
while the memory stays shared. From then on:

- `open`, `dup2`, `close` and `chdir` in one strand do not affect any other.
- Pipes are ordinary kernel pipes. A reader sees end of file when the last write end closes, in any table, exactly as
  between processes.
- A child process started from a strand inherits that strand's descriptors and directory, so in-process stages and
  external programs mix in one pipeline with no bridge.
- Offsets belong to the open file, so `{ a; b; } > f` and `a & b &` share an offset as they would after `fork`.

Launching a strand is a short handshake: the parent prepares the pipes, starts the thread and waits; the new thread
unshares, closes the runtime's internal descriptors it must not keep (a stray pipe writer would keep end-of-file
away forever), takes a Lua state from a pool, copies the shell state, and signals that it is ready. Only then does
the parent go on. The shell state is plain data (strings, numbers, tables; functions are handles into a shared,
immutable code store), so copying it is total and testable. A table reached by two paths stays one table in the
copy, as `fork` would keep it.

**Background jobs are processes.** A strand works for anything the shell waits for. A job started with `&` is
different: the shell may exit before it, `$!` must be a pid that `kill` and other programs can use, and stopping
and continuing a job are things the kernel does to processes. So a `&` job runs as a real process of the same
binary, started with a copy of the shell state. It is one of the places where dialectsh gives up threads to keep the
shell's behaviour, next to external programs and the utilities that run as child processes.

A background subshell can replace an ignore set by the shell's `trap ''`. It keeps the original shell's record
of signals ignored at startup. A fresh non-interactive `sh` or `bash` takes its own record at launch, even when
it runs in a thread. Signals in that record stay ignored.

### Applets: utilities as threads

The bundled utilities come from toybox (0BSD) and onetrue-awk, plus a set written in Lua. A C utility becomes a
thread-safe applet mostly by an **automated** change at build time, with targeted patches and runtime shims where
needed:

1. **No mutable process globals.** Every mutable global and function-local static becomes `_Thread_local`. A fresh
   thread therefore starts with fresh initial values, and no reset code is needed. A build gate checks the object
   files: an applet with a symbol in writable process-global data fails the build, except for a short list of names
   that are effectively constant.
2. **Heap and streams through a shim.** `malloc` and friends are tracked per thread and freed when the applet ends;
   `stdin`, `stdout` and `stderr` are per thread.
3. **`exit` unwinds.** It jumps back to the thread's base instead of ending the process.
4. **Cancellation.** Blocking calls return `EINTR`, and reads and writes poll for a pending signal, so `kill` and
   `timeout` stop an applet. When the bundled `timeout -s INT` identifies its child through `/proc` as running
   the same executable, it marks the interrupt so the child also interrupts its in-process commands.
   With `--foreground` it signals only the child. If marking fails, it sends a plain interrupt.
5. **Forbidden calls.** No `fork`, `setlocale`, `signal` or `atexit`; a second gate checks the imports that act on
   process-wide state. The gates are checks, not a proof of thread safety.

The applet registry records whether each native applet can run as a thread.
A native applet runs in-process only when it passes the two build gates, gives the same output as a thread, as a
child process and as the host's own tool on a test set, survives a stress run under AddressSanitizer, and stops
when cancelled. Other native applets run as child processes of the same binary. These include `tar`, `cpio`,
`bzcat` and `xzcat`, because a crash in a thread would end the session.

The Lua utilities run in-process. For example, the built-in checks `gzip -t f.gz` and `unzip -qqt z.zip`
both run without starting a child process.

Without a policy, the runtime passes calls it recognizes as unsupported to the next program of that name
on `PATH`, skipping links to dialectsh. Before launch it checks option names for `awk`, tests and actions
for `find` and operand names for `dd`. For `dd` it also checks `status` and every entry in `conv`, `iflag`
and `oflag`. Examples that use the host include `awk --sandbox`, `find . -fprint list`, `dd conv=swab`
and `dd iflag=nocache`. Here the host's GNU sort answers as one child process.

```console
$ DSH_STATS=1 dialectsh-sh -c "printf 'b\na\n' | sort -S 1M | head -n 1"
a
[stats] children=1 strands=3 applets=1
```

If there is no such program, these calls fail with a message and status 2. Checks before launch do not
cover every operand value. An error reported by a running utility does not trigger a retry.

The bundled `dd` reads `x` as multiplication, so `count=0x2` warns and copies zero blocks.
It rejects a minus sign on any factor, including `-0`, before opening the output.
For `iflag=direct` or `oflag=direct`, both ends of the circular buffer are page-aligned.
Full blocks and offsets on the direct side must meet the filesystem's alignment requirements.
For a named output, `dd` switches to buffered writes at the first short output block.
On inherited output, `oflag=append` appends each write without changing the caller's file flags.
On a pipe, each nonempty read counts as one block for `skip`. With a `B` suffix or `iflag=skip_bytes`,
`dd` counts the bytes read. If a skipped block is short or the pipe ends before the skip finishes,
`dd` warns on standard error unless `status=none` is set. It still applies the output seek.

Before opening the output, the bundled `dd` and `truncate` check that each size with its suffix
applied fits in a signed 64-bit integer. For `truncate -s`, the rounding operators `/` and `%`
require a positive divisor. A reduction stops at zero. If growth would overflow, the file keeps
its original size.

### Command lookup

`PATH` order decides, as in any shell. When the first match on `PATH` is the system's own copy (`/usr/bin/sed`) or a
link to the dialectsh binary itself, the built-in utility runs in its place, in-process. Any other file runs as
itself, so a GNU sed in `/usr/local/bin` that comes first on `PATH` is the one you get. In sh, replacing a
cached link to dialectsh with a wrapper takes effect on the next invocation. For locale collation outside
the C locale family, Bash mode keeps the system's `sort`, `join`, `comm` and `uniq` when they come first.
The locale includes command assignments such as `LC_ALL=en_US.UTF-8 sort`.
Under a policy (`DSH_POLICY`) that does not set `R.hostfallback = true`, Bash mode uses the bundled `sort`, `join`, `comm` and `uniq` in byte order; with it, the host's program runs and the exec event carries `ev.fallback`.
When no file of that name is on `PATH`, sh and dialectsh script still run the bundled utility.
Bash reports "command not found".
A trailing slash on the system directory keeps the same dispatch. In sh, a relative or empty entry before
a system directory is searched again after `cd`, even if the previous match was an absolute path.
The same lookup rule applies in make, just, ninja and task recipes and to commands started by `env`, `xargs`,
`timeout`, `nohup`, `nice` and `find -exec`, even as the last command of `bash -c`. Shell text passed to `sh -c` follows
sh rules.

The name `sh` is dialectsh's sh in every frontend; for Python's `subprocess` and `os.system` only under a policy. The
name `bash` is dialectsh's bash in `dialectsh-bash`, `dialectsh-zsh` and task recipes, also behind the bundled utilities
that start a command (`nohup bash`, `find -exec bash`, `tar -I bash`). Elsewhere it is the host's bash, an outside
program: in `dialectsh-sh`, dialectsh script's `run { }`, Python's `subprocess`, nu, make, just and ninja, and in text
that a utility gives to sh (`sh -c`, awk's `system()`, `watch` without `-x`, `tar --to-command`), also when
`dialectsh-bash` started it. By their path, `/bin/bash` and `/bin/sh` are the host's in every frontend. A policy sees
the host's shell start with `cmd` `"external"` and nothing of what it does: rule on that. A script whose first line is
`#!/bin/bash` or `#!/usr/bin/env bash` is run by dialectsh's bash wherever `sh` is dialectsh's sh; the body of a just
recipe that starts with such a line is run by the interpreter it names, the host's.

A call that a bundled utility does not support goes to the host's program of that name, and what that program starts is
the host's too: `env -a NAME bash`, `time -v bash`, `xargs -p bash`. Under a policy such a call is refused, unless the
policy sets `R.hostfallback = true`. Under `--untrusted` it is refused, whatever `R.hostfallback` says, when it can start
a command, and else handed over: `find -fprint`, `tar --posix`, `rg --json` and `sort -S` work.
`proto/lib/rt/starts.lua` decides:

* always refused: awk (its program may have `system()`; one that only has another `TZ` is run by the bundled awk), env,
  httpd (its configuration names programs), nice, taskset, time, timeout, watch and xargs;
* refused with an option that starts something, also abbreviated: find `-exec`, `-execdir`, `-ok`, `-okdir`; tar `-I`,
  `-F`, `-M`, `--to-command`, `--checkpoint-action`, `--rsh-command`, `--rmt-command` and an archive `HOST:FILE`; rg
  `--pre`, `--hostname-bin`; cpio `--rsh-command` and `HOST:FILE`; zip `-T`, `-TT`; sort `--compress-program`;
  install `-s`, `--strip-program`; man unless it is `man -w`, because of its pager;
* refused when a variable asks for it (`TAR_OPTIONS`, `TAPE`, `RIPGREP_CONFIG_PATH`, `ZIPOPT`, `ZIP`, `MANOPT`).

A call that is not clear is refused too. So is one that could make what the bundled utility refuses to make, a hard link
or a special file, under any policy as well as untrusted (below, "What a policy always refuses"). What is handed over
gets an environment of its own
(`proto/lib/rt/hostenv.lua`), so that neither a program the host's starts by its own choice (gzip for `tar -z`,
`rg -z` and `file -z`) nor code it loads is the script's. `PATH` is `/usr/bin:/bin:/usr/sbin:/sbin`, whatever the script
has set: a compressor in another directory, `/usr/local/bin/xz` for example, is not found there, and the call fails. Of
the other variables it gets the locale, the terminal, `HOME`, and those that only change output or options (`TZ`,
`LS_COLORS`, `BLOCK_SIZE`, `TAR_OPTIONS`, `XZ_OPT` and the like). All others are left out, also ones you had exported
before the session: `OPENSSL_CONF`, `EDITOR`, `PAGER`, `SHELL`. Of the names that no child gets from the script, it
gets `TMPDIR`, `TZDIR` and `LOCPATH` with the values the session started with, and not the others (`BASH_ENV`, `ENV`,
exported bash functions, `*_PROXY`): in a session that a script started, those values are that script's. Programs that
the script itself runs are not concerned: they get its environment, without the names that no child of an untrusted
session gets from the script (`LD_*`, `GCONV_PATH`, `BASH_ENV` and others).

Without a policy and trusted, `stdbuf` prefers the host's utility for the command it is given, except for `sh` and
`bash`: `stdbuf -oL nice bash` ends in the host's bash. The utilities that dialectsh's shell then starts honour what
`stdbuf` asks for standard output and error where they are toybox's or awk (`cut`, `uniq`, `sed`, `grep`, `tr`). `uniq`
prints a line only when the next different one arrives, the host's when the line itself does. Those that read all their
input before they write (`nl`, `fold`, `comm`, `pr`, `jq`, `rg`), `expand` and `unexpand`, and the setting for standard
input, do not follow it.

`nohup` is always a process of its own, which becomes the command: the command goes on when the terminal closes or the
shell gets a hangup, also in a pipeline, a subshell or a function. When a hangup ends dialectsh script, make, just,
ninja or task, the commands they wait for get SIGHUP too. One that ignores it is left running. One that catches it and goes on is
ended by dialectsh script. make, just and ninja leave it when it is a program of the host (`/bin/sh` with a `trap`), and
end it when it is a script that dialectsh's own `sh` or `bash` runs; task leaves both. What a dialectsh script's own
clean-up ends is ended all the same: `j.kill()`, and in `onExit` and `finally` blocks a time limit (`.timeout`,
`withTimeout`, the 5 s for all of them). Any other signal that ends them ends their commands. Python ends at once and
leaves its commands, as CPython does. Where `unshare` is refused, dialectsh script leaves one that catches the hangup
too.

`type`, `command -v`, `command -V` and `which` name that file. In Bash mode with `PATH=.:/usr/bin`, the
three builtins recheck `.` before reporting a cached system path. A local match leaves that cached
path available after `cd`. An explicit `hash -p` entry keeps its path.
With `PATH=/usr/bin`, `type grep` prints
`grep is /usr/bin/grep` even when the built-in grep runs in its place. In `dialectsh-sh`, `hash grep` checks
the lookup and bare `hash` prints nothing. To run the host's grep, use `/usr/bin/grep` or `$(command -v grep)`.

## C core and Lua runtime

dialectsh is a small C core under a larger Lua runtime.

| Layer | Language | What it does |
| --- | --- | --- |
| core | C | strands, applets, fd tables, process launch and reaping, signals, the terminal; bindings for PCRE2, zlib, zstd, SQLite, curl with mbedTLS |
| applets | C | toybox and onetrue-awk, converted to thread-local state at build time |
| runtime | Lua 5.4 | the shell state, words and expansion, commands, redirections, jobs, traps, value pipelines, hooks |
| frontends | Lua | one compiler per language, from source text to Lua text |
| libraries | Lua | the dialectsh script library, the Lua utilities, the frontends' own runtimes |

The C core exposes a small API to Lua. Generated code never calls it: it calls the runtime (the `R.*` functions you
see in `--dump` output), and the runtime calls the core.

The Lua half is read through one seam in the core. A **development build** reads it from `../lib` relative to the
binary (or from `DSH_LIB`), so a change takes effect without a rebuild. A **release build** compiles it into the executable: every file is
compressed with zstd against one dictionary trained over the whole library at build time, and decompressed on first
use. A release binary ignores any outside library directory, so the binary and its runtime are one unit.

The build needs only a POSIX sh and a C11 compiler. Its first step compiles a plain Lua interpreter from the vendored
sources; every later step (code generators, file copies, the symbol gates, the library embedding) is a Lua script
run by it.

## Frontends compile to Lua

Every language but jq is a **frontend**: a parser and a compiler to Lua text, and nothing else. (jq is an
interpreter written in Lua; it runs as dialectsh-jq and in `jq { }` blocks.) A frontend is loaded in an environment
without the runtime or the operating system. It gets read-only views of what it needs: the session's aliases and
options, command signatures, and for nu a way to read the files it `source`s or `use`s. So it cannot contain runtime
code, and its output depends only on the source and those views. The point is to keep frontends small and testable; it is not a
security measure.

Generated code is a function of one argument, the shell state `S`, and calls `R.*`. You can see it with `--dump`:

```console
$ dialectsh --dialect sh --dump 'grep -c x f | sort > out'
return function(S)
R.pipeline(S,{function(S) S.tail=true S.line=1 R.simple(S,{"grep","-c","x","f"},nil,nil,1) end,function(S) S.tail=true S.line=1 R.simple(S,{"sort"},nil,{{1,">","out"}},1) end},false)
end
```

`R.pipeline` starts one strand per stage, and `R.simple` runs one command after expansion: here `{1,">","out"}` is
the redirection of descriptor 1. Two rules keep this safe across threads:

1. **Bodies that may become a strand capture nothing.** A subshell, stage, `&` or `$(…)` body is moved to another
   Lua state (or, for `&`, another process) as code, so it may not close over local variables. The runtime rejects a body that does.
2. **The shell state is plain data plus code handles.** The copier rejects what it cannot copy faithfully; it never
   drops or duplicates something silently.

**Words keep their origin.** A shell word is not a string to expand later but a list of fragments, each tagged as
literal or expansion, quoted or not, list or scalar. Splitting and globbing apply only to the fragments that call for
them. This is how `"$a"$b*` comes out right, and it is also why a value inserted by a typed language can never be
re-read as shell syntax.

**One complete command at a time.** POSIX requires that aliases and syntax errors take effect command by command, so
a frontend yields its output in units and the runtime drives them. `eval`, `source`, `sh -c` and traps all go
through the same entry point, in any registered language.

The frontends in 0.1:

| Frontend | How it maps onto the runtime |
| --- | --- |
| sh | the reference: words, fields, jobs, traps |
| bash, zsh | one parser and runtime with a bash and a zsh dialect switched on; arrays, `[[ ]]`, `(( ))`, process substitution |
| nu | typed values: lists, records, tables and closures, as lazy pull streams inside one strand |
| make, just, ninja, task | a parser plus a small runtime each; targets and recipes become tasks of one shared task engine; recipes run through dialectsh's own sh or bash, in-process |
| jq | an engine in Lua, used by the `jq` command in every shell and by the `jq { }` block |
| python | experimental: a subset of Python 3.13 compiled to Lua, with its own object model and a standard library written in Lua, each module loaded on first import (see [the python page](frontends/python.md)) |
| dialectsh script | a typed, Kotlin-like language; commands only inside blocks (see [the tour](tour.md)) |

## Bytes and values

Bytes travel in kernel pipes between strands, applets and children. There are no user-space ring buffers:
back-pressure, end of file and `EPIPE` are the kernel's.

Typed dialects (nu, dialectsh script's tables and sequences) pass **values** between stages inside one strand, as
lazy pull streams: each stage asks the one before it for the next item, so `first 5` on an endless source stops it
after five. Where a value stage meets a byte stage (`[1 2 3] | ^sort`), the runtime bridges the two with one poll
loop over non-blocking pipes. Values never cross strands by reference; crossing means a copy.

## Hooks and policy

All dialects pass a few choke points, after expansion, with the final data:

| Event | What a hook sees | What it may do |
| --- | --- | --- |
| `exec` | command name, argv, command kind, external path if applicable, cwd, environment | allow, deny, answer with a status, replace argv for shell commands |
| `open` | path, resolved path (`real`), mode (file redirections, opens by utilities, the names utilities replace, make or remove as a part of their work, the script File API) | allow, deny |
| `look`, `fs` | file facts and file changes made by dialectsh script's File API | allow, deny |
| `net` | the HTTP client's requests and connections | allow, deny |

File redirections raise separate `open` events before `exec`. Denying a command or returning a status at
`exec` leaves any file creation or truncation in place, so a policy is not a dry run: with a hook that answers every
command with status 0, `sort g > f` still empties `f`.

The hooks are experimental, and their interface will change. A policy is a Lua file named by the `DSH_POLICY`
environment variable. It is read once at start, before any code runs, and its hook list is
then fixed for the process; it is passed on to every strand and to dialectsh's own child processes. Here is an audit
log that also refuses `rm`:

```lua
R.cooperative = true
R.hooks[1] = function(S, ev)
  if ev.kind == "exec" then io.stderr:write("audit: ", table.concat(ev.argv, " "), "\n") end
  if ev.kind == "exec" and ev.name == "rm" then return {deny = true} end
end
```

```console
$ DSH_POLICY=$PWD/audit.lua dialectsh-sh -c 'touch f; rm f; echo "rm status $?"; sh -c "rm f"'
audit: touch f
audit: rm f
dialectsh-sh: 1: rm: denied by policy
audit: echo rm status 126
rm status 126
audit: sh -c rm f
audit: rm f
sh: 1: rm: denied by policy
```

`R.cooperative = true` says that the policy is for audit and control of scripts you trust: they run as they would without a
policy, apart from the calls refused under any policy (below, "What a policy always refuses"), and the hooks see what they do. Without it, a policy makes the session untrusted: dialectsh script runs in its
restricted mode (see below), where for example `.capture()` is refused, and an event kind that the policy does not
declare (see `R.events` below) is denied instead of allowed. The one exception is `look`: undeclared, it is allowed without
being asked, because the names and facts of files show in other ways too: the globs of a shell word and `test -e` raise
no event. To have a say, declare it, `R.events = {"exec", "open", "look"}`, and let the hook answer
`if ev.kind == "look" then return {deny = true} end`.

The nested `sh -c` is not a new process: it re-enters the same resolver, so the hook sees its `rm` too. The same
holds for `env`, `xargs`, `find -exec`, awk's `system()` and make recipes.
A rule on a command's name refuses that command, not the effect: `find -delete`, `unlink`, `mv` or another
program that removes files still runs, each asked under its own name.

### Event fields

A hook gets one table per event, `ev`. These are all the fields; a field the event does not carry this time
(`real` for a builtin) is nil, and so is a field of another kind (`ev.name` on an `open`). Reading a name that no
event has (`ev.resolved`, `ev.file`) is an error that names the field and lists the kind's fields. A hook that
fails denies the operation, so a misspelt field fails closed and says why instead of never matching.

Fields are strings unless indicated otherwise. Read `ev.cwd` and, on `exec`, `ev.env` directly. They are filled in on first
access, so `pairs(ev)` and `rawget` can miss them.

| Kind | Field | Value |
| --- | --- | --- |
| all | `kind` | `"exec"`, `"open"`, `"look"`, `"fs"` or `"net"` |
| all | `cwd` | the current directory, absolute |
| `exec` | `name` | what runs, without directory: `"rm"` for `/bin/rm`. A bundled utility reached another way (`toybox rm`, `exec -a rm`, a link named `rm` to dialectsh) is asked under its own name too |
| `exec` | `argv` | a list of strings after expansion, with the command in `argv[1]`. In Nu, a flag that takes a value includes that value even when it is `false` or `true`. An enabled switch appears by name alone |
| `exec` | `cmd` | `"builtin"`, `"special"`, `"function"`, `"applet"` (a bundled utility in C), `"lua"` (a bundled utility in Lua), `"external"`, `"nu"`, `"nu-def"` or `"builtin-table"`. An unresolved command can have nil here |
| `exec` | `path` | the external program's path, given directly or found on `PATH` |
| `exec` | `real` | an external program: that file with every link resolved, the file that runs |
| `exec` | `interp` | an external `#!` script: its interpreter |
| `exec` | `fallback` | `true` when the host's program runs because the bundled utility does not support the call (`R.hostfallback`) |
| `exec` | `env` | the command environment, a table mapping string names to string values. For external processes this includes Bash’s adjustments to `_` and `SHLVL`, filtering of script-supplied variables and restoration of start-only values such as `TMPDIR`. When the command is dialectsh itself, the event also shows the `DSH_*` variables the shell adds to pass its policy, the untrusted mode and its memory limit to the child (`DSH_POLICY`, `DSH_POLICY_FD`, `DSH_UNTRUSTED`, `DSH_MEMLIM`, `DSH_LIB`) |
| `exec` | `ins` | in a dialectsh script `run { }` before any rewrite, one boolean per `argv` entry, true for inserted values and glob matches. The bundled `env`, `nice`, `time`, `timeout` and `xargs` preserve each forwarded word’s flag. Words added or substituted from `xargs` input count as inserted. If the wrapper starts afresh as a separate utility process, its new invocation has no `ins` |
| `open` | `path` | the path as written, relative or absolute |
| `open` | `real` | the resolved path. If resolution fails, the unresolved suffix can follow the resolved prefix |
| `open` | `mode` | `"<"` read, `">"` write, `">\|"` force write even with noclobber, `">>"` append, `"<>"` read and write |
| `open` | `excl` | `true` for an exclusive create, including bundled `mktemp`, new `gzip` and `gzip -d` outputs, and `File.createTemp()` |
| `open` | `tmp` | `true` for an unnamed temporary file made in the directory `real`, which ends in `/` |
| `open` | `utility` | `true` for opens by C applets such as `cat`. The Lua utilities `jq` and `zip` leave it nil on input reads, as do shell redirections and the File API. |
| `open` | (names) | `install`, and `mv` to another file system, write the new file under a temporary name beside the target (`.cp-HEX`) and then rename it; `ln -f` makes the link so (`NAME_XXXXXX`). The policy is asked about both names: one that allows only the target must allow these too |
| `look` | `op` | `"stat"`, `"dir"` (a listing) or `"glob"`: the dialectsh script File API and globs, nu `ls` and `glob` |
| `look` | `path`, `real` | as for `open`. A glob can give just the pattern in `path`, with `real` nil |
| `fs` | `op` | `"unlink"`, `"rmdir"`, `"rmtree"` (one event for the whole tree), `"mkdir"`, `"rename"`, `"chmod"`, `"utime"`, `"symlink"`: dialectsh script File API changes only; the `rm` applet is an `exec` |
| `fs` | `path`, `real` | as for `open` |
| `fs` | `to`, `toReal` | `rename` gives the written and resolved destination. For `symlink`, both fields contain the literal target. |
| `fs` | `mode` | Octal text for `chmod` and explicit directory modes. Ordinary `mkdirs()` leaves the field nil. |
| `net` | `phase` | `"request"` for each hop, then `"proxy"` for a proxy connection or `"connect"` for a direct connection |
| `net` | `method`, `url`, `scheme`, `host`, `port`, `path` | The HTTP request. `url` keeps only query keys. `port` is the origin port at `request` and the peer port at `proxy` or `connect`. |
| `net` | `ip` | the peer's IP address in `connect` or `proxy` |
| `net` | `proxy` | the proxy in use, if any, including in `request`. The runtime strips credentials from proxy URLs |

The `utility` flag marks the native utility hook. Lua's `io.open` leaves it nil.
On `net` events, `port` is a number and `url` shows `…` in place of each query value.

Policies declare the kinds beyond `exec` and `open` they handle with `R.events = {"exec", "open", "look", "fs",
"net"}`. A generic logger can use `rawget(ev, "name")` to skip the field check.

This policy denies every open below a directory named `secret`, whatever path names it:

```lua
R.cooperative = true
R.hooks[1] = function(S, ev)
  if ev.kind == "open" and ev.real:find("/secret/", 1, true) then return {deny = true, why = "secret"} end
end
```

A bundled utility asks about every name it opens, and about each one it makes, replaces, renames or removes on the
way, as a write (mode `">"`): the file that `sed -i` or `patch` rewrites, a backup, a `.rej` file, the input that `gzip` or
`tar --remove-files` deletes, the directories and links that `cp -r`, `tar -x`, `unzip` and `install -D` make, the
file whose times `touch` sets (what a link leads to, except with `-h`). The experimental Python frontend's `os`, `shutil`,
`tarfile` and `tempfile` ask the same way, `os.remove`, `os.mkdir` and `os.chown` included; `os.link`, `os.mkfifo` and
`os.mknod` ask and are then refused, as hard links and nodes made by the utilities are; `shutil.rmtree` asks about every
name in the tree and removes nothing when one is refused. The names inside a directory that is renamed are not asked about. A directory
that is already there and that the policy keeps from being written keeps its mode and times under `tar -x` and `cp -a`;
what goes into it is asked about on its own.

What the question is worth differs. An open, and any change made by a utility written in Lua or by Python, acts in the
directory that was resolved for the question. The utilities in C ask about a name and then act by that name, so another
process (or the hook) that replaces a directory on the path in between is not noticed. That holds for what they do beside
opening files: replacing, renaming, removing, making directories and links, and setting modes and times in `cp`,
`install`, `mv -b`, `ln`, `tar`, `cpio`, `sed -i`, `dos2unix`, `unix2dos`, `touch`, `shred`, `mktemp -d` and the fallback
form of `patch`. The private directory `.dsh.XXXXXXXX` in which a Lua utility writes a file before it renames it over
the one it asked about raises no event, nor do looking at a file's facts and listing a directory.

A `#!` script of an outside interpreter (perl, python3) has such a window too. The interpreter opens the script by its
name, after the hook has allowed the file of that name. dialectsh compares the two just before the start, so an exchange
seen by then is refused; one made after that, by another process that replaces the file or a directory or link on its
path, is not noticed, and the other script runs. Text written into the same file in between is not noticed either. A policy that sets `R.strictinterp = true` closes the window by
refusing every such script (status 126). Scripts that dialectsh's own sh or bash runs are not affected, and an outside
interpreter started by its own name with the script as an argument (`perl x.pl`) is not refused: rule on its `argv`.

Python's sockets raise no event, so under a policy they are refused with `PermissionError`: servers, UDP and Unix-domain
sockets and TCP connections, with them `http.client` and `urllib` for `http:` URLs. For `https:` URLs these two send the
request as dialectsh script's `http` does, with its `net` events. Bash's `/dev/tcp` is refused as well.

The commands whose whole effect is such a change (`mv`, `rm`, `rmdir`, `unlink`, `mkdir`, `mkfifo`, `chmod`, `chown`,
`chgrp`, a new link by `ln`, and `find -delete`) raise no `open` event: their `exec` event is the one to rule on.
A policy that must keep a directory out of reach also needs `fs` rules for File API changes and `exec`
rules for these commands. The `fs` events cover File API renames and removals, not those made by bundled utilities.
For example, this open-only policy allows `mv secret s2; cat s2/key` to read the renamed file.

`mv` to another file system copies, and that does raise `open` events. Onto a name that exists there are two for writing:
one for the target and one for a temporary name beside it, `.cp-` and up to 16 hexadecimal digits
(`/mnt/dir/.cp-32250dd695d3aac2`), which is then renamed over the target. A rule that allows only the target's own path
refuses the move, and the source stays. Allow the directory, or that name in it.

```console
$ mkdir secret; echo key > secret/key
$ DSH_POLICY=$PWD/deny.lua dialectsh-sh -c 'cat secret/key; read x < secret/key; cd secret && cat ./key'
cat: secret/key: Permission denied
dialectsh-sh: 1: secret/key: denied by policy
cat: ./key: Permission denied
```

### Calls that a bundled utility does not support

Without a policy, the runtime passes a call it recognizes as unsupported to the host's program of that name.
Under a policy the call fails with status 2 because the host's program would be outside the hooks.
A policy that sets `R.hostfallback = true` allows the host's program, and the hook sees it as an external
command with `fallback = true`.

### What a policy always refuses

Under a policy, whatever it sets, and under `--untrusted` the bundled utilities make no hard link, FIFO, socket file or
device file: `ln` without `-s`, `link`, `cp -l` and `mkfifo` fail, `cp -r`, `mv` to another file system, `tar -x` and
`cpio -i` and `-p` leave out the special files and say so, and a copy that should keep files linked to each other
(`cp -a`) copies each. Of the names of one file in an archive, `tar` keeps the first and leaves out the links to it.
`cpio` leaves out every name of a file that has several, so its contents are missing afterwards; it names them and ends
with status 1. No event would show a hard link, and it is a second path to a file that a path rule denies.

Neither does the host's program make them in place of ours. A call with an option that the bundled utility lacks fails
with status 2 and a message, under `R.hostfallback = true` and `--untrusted` too, when it could make one
(`proto/lib/rt/refused.lua`): every such call of `mkfifo` and `mv`; `ln` unless `-s` stands before the first operand
and before any option that is unknown; `cp` with `-l`, `-r`, `-R`, `-a`, `-d`, `--preserve=links` or `--preserve=all`;
`tar -x`, also from `TAR_OPTIONS`; `cpio` with `-i` (unless `-t` stands there, as `-s` for `ln`) or `-p`. A tree or an
archive is not searched for links first: `tar --totals -xf a.tar` is refused, `tar -xf a.tar`, `tar --totals -tf a.tar`
and `ln -i -s a b` work. A program that the script starts by its path (`/usr/bin/ln`), and any other outside program,
does what it does: rule on its `exec` event.

### Rules for HTTP: `R.net`

A policy can list the addresses that dialectsh script's `http` (and Python's `https:` requests) may reach. The list is
asked before the hooks get their `net` events, and needs `"net"` in `R.events`:

```lua
R.events = {"exec", "open", "net"}
R.net = {
  allow = {"api.github.com", "*.example.org", "10.1.0.0/16", {host = "intranet.test", scheme = "https", port = 443, path = "/api"}},
  deny = {{host = "*.example.org", path = "/admin"}, "169.254.0.0/16"},
}
```

* An entry is a name, `*.` and a name (any name below it), an IP address or a range, or a table with `host` (one of
  these) and, as wanted, `scheme`, `port` and `path`; all of them must fit. With an `allow` list nothing else passes.
  `deny` wins over `allow`, with one exception, a name behind a proxy (below): with the example above, a request
  through a proxy for `x.example.org` passes even if that name leads to `169.254.169.254`. Every redirect is judged as
  a request of its own, and so is a request on a connection that is still open.
* A name entry is compared with the name in the URL, an address entry with an address in the URL and else with the one
  the name leads to, before the connection is made. A denied name does not deny its address, nor the other way round.
  Of a name with several addresses each is judged on its own when its turn comes: a refused one is not connected, and the
  next is tried. So `deny = {"127.0.0.1"}` lets `http://localhost/` through to a server that also listens on `::1`, where
  `localhost` is both. Deny every address that is meant, here `"127.0.0.0/8"` and `"::1"`.
  `0.0.0.0` and `::`, which lead to this machine, are judged as `127.0.0.1` and `::1` too. An IPv4 address inside an IPv6
  one (`::ffff:10.0.0.1`, `64:ff9b::a00:1`) is judged as the IPv4 address, so an entry names that one. A range in
  or around `64:ff9b::/96` is therefore an error when the policy is loaded. So is a host of numbers only that is not an
  address in the usual form: `127.1`, `2130706433` or `0x7f000001` in an entry is not read as an address. The message
  says what to write.
* `path` covers the path and all below it, compared as a server reads it: `%61` is `a`, and `/x/../admin` is `/admin`.
  Upper and lower case differ, also where a server treats them alike. A path that servers read differently is refused as
  soon as a `path` entry would have to judge it, in `allow` and in `deny`: one with an empty segment (`//admin`), a
  `;`, a `\`, an encoded `/`, `\` or `%`, a `%` that encodes nothing, or a control character.
* An untrusted script does not reach private, loopback and link-local addresses unless an address entry in `allow` covers
  them. Under `R.cooperative = true` there is no such default.

**Through a proxy** the proxy looks up the name, and dialectsh does not learn the address. An address entry that applies to
such a request therefore refuses it, whether it stands in `allow` or in `deny`, and the message says so. An `allow` entry
for the name admits it, also when `deny` has address entries: whoever writes it answers for where the name leads. An
address in the URL is judged as usual. So a policy with `R.cooperative = true` that has no `allow` list and an address in
`deny`, say `deny = {"169.254.0.0/16"}`, refuses every name through a proxy. Write an `allow` list with the names that the
script needs; there is no entry for all names. To admit all of them, leave the address entries out and judge the
request in a hook for `net`. An untrusted script's request for a name always needs an `allow` entry for it. The
address of the proxy itself is judged by no entry; the hooks see it in the phase `proxy`.

The proxy is the one of the start environment (`http_proxy`, `https_proxy`, `no_proxy`), which the script cannot change.
For untrusted scripts `R.net.proxy = "http://host:port"` replaces it, and `no_proxy` with it. Under `R.cooperative = true`
`R.net.proxy` has no effect. `R.net.ca` names a file of certificates to trust in place of the system's;
`R.net.insecure = true` turns the check of certificates off, for untrusted scripts only.

### No security boundary

**Hooks are visibility and cooperative control. They are not a security boundary.** What dialectsh runs itself,
in-process or as its own child process (`&` jobs, a nested `sh -c`, `env`, `xargs`, `find -exec`, make and ninja
recipes), goes through the policy. An external program is different: the hooks see it start, and what it does inside itself is outside them.
With the same policy, perl removes the file that `rm` could not, and the hook sees only perl's command line:

```console
$ touch f
$ DSH_POLICY=$PWD/audit.lua dialectsh-sh -c 'perl -e "unlink q(f)"; ls'
audit: perl -e unlink q(f)
audit: ls
audit.lua
```

Inside the process there is no boundary either. All threads share one address space, so a bug in Lua, in a bundled
library or in an applet can do anything the process can.

dialectsh also has an experimental restricted mode (`--untrusted`, and any policy without `R.cooperative = true`): a reduced
dialectsh script language, no Lua or Python, and in every language some refused operations (hard links and special files made by the bundled utilities or by the host's
in their place, `/dev/tcp`, HTTP that no policy allows), a cleaned environment for child processes, and a limit on threads (`R.limits.strands`, 1000) and memory. It
runs any external program that the policy does not refuse. Memory (`R.limits.memory`, 8 GiB unless the policy sets it) is charged
for strands' Lua states, the utilities' heap and the C libraries (SQLite, zlib, PCRE2, zstd). The script itself runs
in the main Lua state, which is not capped, and so do the bundled Lua utilities it runs in the foreground (but while a trap on a signal that would end them is set, such as INT or TERM, each has a strand of its own, which is charged): limit them from outside (`ulimit -v`, a cgroup, a container). The limit covers the whole session's use in this process; a C utility that runs as its own process (awk, sort, grep and the other bundled C utilities after `ulimit`, as the last command of `bash -c`, tar, cpio, bzcat, xzcat, or where `unshare` is unavailable), a bundled utility written in Lua (jq, zip, unzip, rg and others) that does, and a shell started as its own process (`sh -c … &`, `nohup sh -c …`, any job) receive a limit set by the policy from their parent. Such a process applies it before it runs, a shell or Lua utility to its main state too (the limit of such a process is the smaller of the policy limit and 8 GiB: a policy that raises `R.limits.memory` above 8 GiB does not raise it for these processes, and a `DSH_MEMLIM` set by anything else can only lower it), and counts its own use against it separately from the parent: each such process may use up to the full limit, so a script that starts many of them can hold more than the limit in total.
What the script and its commands write is not limited: use `ulimit -f` (the size of each file; the kernel ends a process
that passes it, or the write fails where SIGXFSZ is ignored), a disk quota or a file system of a fixed size.
`.capture()` is refused with a message that names `for (line in run { … })` and `.result()` as the ways to read the output.
The mode catches mistakes in scripts you trust. It is not built to withstand attacks, and 0.1 makes no security claim for it. For
untrusted code, use an OS mechanism around the whole process: a container, a separate user, seccomp or Landlock.

With bubblewrap, for example, a script can read what you can read, but writes only below the current directory and has no
network:

```sh
bwrap --ro-bind / / --bind "$PWD" "$PWD" --dev /dev --proc /proc --tmpfs /tmp --unshare-net dialectsh-sh script.sh
```

## What is unusual, and why

| Choice | Why |
| --- | --- |
| Threads with private fd tables instead of `fork` | Utilities keep their ordinary `open`, `read`, `write` and `chdir`; nothing is ported to a stream API. Fork semantics (inherited descriptors, per-job cwd, EOF rules) come from the kernel, and subshells run in parallel. |
| Real kernel pipes, not a virtual fd layer | In-process stages and external programs mix in one pipeline. A virtual descriptor layer with buffers in user space would need every utility rewritten against it. |
| Copying the shell state, not sharing it | Copy-on-write tricks on shared state are a known source of leaks between subshells. A total copy of plain data is simple and testable; the cost is memory for each live strand. |
| Automated thread-local conversion of C utilities | A C program written for one process becomes an applet mostly without hand edits; targeted patches and shims cover the rest, and the build gates catch some of what the conversion misses. |
| Threads only on evidence | A utility runs in-process only after it passes the gates, differential tests and a sanitizer run; one that fails goes back to being a child process. |
| Every language compiles to Lua text | One runtime, one set of hooks, one job model for all dialects. Lua text, not bytecode, keeps the generated code readable (`--dump`) and versioned with the source. |
| Frontends are compilers | A frontend gets read-only views of what it needs and cannot reach the runtime or the OS; what it emits is all it can do. |
| Refuse rather than guess | The aim is that an unsupported feature fails with a message saying so. A silently different result is treated as the worst kind of bug, and 0.1 still has some. |

## What it costs and what it saves

Measured on 2026-12-11 with the 0.1 release build, against dash 0.5.12 and GNU bash 5.3.20, on a Debian 13.8 KVM
guest (Linux 6.12, 20 vCPUs of an Intel Core i7-12700H, 51 GiB RAM). Each workload ran five times after a warm-up,
pinned to four CPUs at nice 5, with a warm file cache. The table gives the median wall time in seconds; `>20` means
all five runs hit the 20-second limit. The "dialectsh script" column runs the loops written in dialectsh script,
and the utility rows and `configure` from a `run { }` block. Rows marked `*` had a spread above 25% of the median in
at least one cell: read them as rough.

| Workload | dialectsh-sh | dialectsh-bash | dash | bash | dialectsh script |
| --- | ---: | ---: | ---: | ---: | ---: |
| 10,000 `x=$(printf x)` | 0.66 | 1.05 | 0.99 | 2.00 | 0.85 |
| 2,000 `printf 'alpha\nbeta\n' \| grep alpha \| wc -l` `*` | 0.65 | 0.82 | 1.24 | 1.60 | 0.81 |
| 100,000 turns of `i=$((i + 1))` | 0.56 | 1.33 | 0.07 | 0.23 | 0.04 |
| 1,000 starts of `SHELL -c true` `*` | 8.6 | 10.6 | 0.69 | 0.90 | 27.2 |
| `while read` over a 100 MB file `*` (before the fix, see below) | >20 | 2.03 | 17.4 | 0.75 | 0.77 |
| `grep ERROR` on 100 MB `*` | 0.17 | 0.18 | 0.015 | 0.015 | 0.19 |
| `awk '{print $3}'` on 100 MB `*` (before the fix, see below) | 1.44 | 1.46 | 0.043 | 0.056 | 1.57 |
| `sed 's/service=/svc=/'` on 100 MB `*` | 0.17 | 0.18 | 0.069 | 0.062 | 0.18 |
| `sort` on 100 MB `*` | 0.23 | 0.23 | 0.068 | 0.068 | 0.25 |
| `sed \| grep \| awk \| sort \| uniq -c` on 100 MB | 0.23 | 0.23 | 0.062 | 0.063 | 0.23 |
| `find \| xargs stat \| awk` over 100,000 files | 0.15 | 0.17 | 0.093 | 0.095 | 0.18 |
| SQLite 3.46.1 `configure` `*` | 1.97 | 2.08 | 1.26 | 1.40 | 2.03 |

Two rows predate fixes made after that run: in dialectsh-sh `read` now reads a regular file in blocks, and the
bundled `awk` no longer locks stdio for each byte. Both rows were remeasured on 2026-12-11 with the 0.1 release build
on another machine (openSUSE Tumbleweed, Linux 7.3, AMD Ryzen AI Max+ PRO 395, 32 threads, 125 GiB RAM; GNU bash
5.3.20 and gawk 5.4.1, no dash), with the same workloads, wrapper and five runs after a warm-up. All runs were
steady (spread under 5%). The `bash` column ran GNU awk.

| Workload | dialectsh-sh | dialectsh-bash | bash | dialectsh script |
| --- | ---: | ---: | ---: | ---: |
| `while read` over a 100 MB file | 0.77 | 1.61 | 0.91 | 0.87 |
| `awk '{print $3}'` on 100 MB | 0.17 | 0.18 | 0.045 | 0.19 |

The shell rows were measured again after later work on shell loops and startup, with a 0.1.x release build on the
second machine, against GNU bash 5.3.20 and a Debian build of dash. Each workload ran as one `SHELL -c` script,
pinned to four CPUs at nice 5, with all shells interleaved; the table gives the median of nine runs after a warm-up,
in seconds. The spread was under 17% in every cell and under 5% in most. Two rows are new: 10,000 `( : )`
subshells and 2,000 runs of `/usr/bin/true`. An earlier 0.1 release build, run beside it on this machine, took
0.53 s for the arithmetic loop and 6.3 ms per start in dialectsh-sh; its command substitutions, pipelines and
subshells were within 7% of the new build's.

| Workload | dialectsh-sh | dialectsh-bash | dash | bash | dialectsh script |
| --- | ---: | ---: | ---: | ---: | ---: |
| 100,000 turns of `i=$((i + 1))` | 0.20 | 0.27 | 0.054 | 0.14 | 0.018 |
| 10,000 `x=$(printf x)` | 0.60 | 0.74 | 0.49 | 0.92 | |
| 2,000 `printf 'alpha\nbeta\n' \| grep alpha \| wc -l` | 0.60 | 0.72 | 0.65 | 0.78 | |
| 10,000 `( : )` | 0.54 | 0.64 | 0.46 | 0.84 | |
| 2,000 `/usr/bin/true` | 0.33 | 0.35 | 0.25 | 0.35 | |
| 1,000 starts of `SHELL -c true` | 2.66 | 4.51 | 0.18 | 0.39 | 13.1 |

The startup row was measured once more after later start-up work, the build before against the build after,
interleaved, pinned the same way, median of five runs: 1.74 s for dialectsh-sh
(2.88 s before, in the same runs), 3.36 s for dialectsh-bash (4.75 s) and 5.26 s for dialectsh script (13.65 s);
dash 0.22 s and bash 0.45 s.

Over five more loop bodies, 200,000 turns each (`: $((i+=1))`, `echo x >/dev/null`, `test -n x`, two
`${x#*/}`-style trims, and a function call), dialectsh-sh took 1.2 to 1.8 times as long as bash and 3.3 to 4.9
times as long as dash, and dialectsh-bash 1.8 to 2.7 times as long as bash.

What the numbers say:

- **Faster than bash: `$(…)`, subshells and short pipelines.** They start threads, not processes. On the first
  machine dialectsh-sh was 3.0 times faster than bash for the command substitutions and 2.5 times for the
  pipelines, and faster than dash too. On the second machine, where a process starts faster, dialectsh-sh was 1.5
  times faster than bash for the command substitutions and the subshells and 1.3 times for the pipelines; there dash
  was faster than dialectsh-sh for the command substitutions (0.49 s against 0.60 s) and the subshells (0.46 s
  against 0.54 s), and slightly slower for the pipelines. dialectsh-bash is faster than bash in all three, and slower
  than dash. An external command costs about what it costs in bash (dash: 0.25 s against 0.33 s).
- **Slower: startup.** One `dialectsh-sh -c true` costs about 1.7 ms on the second machine (2.7-2.9 ms before the
  start-up work), against 0.2 ms for dash and 0.45 ms for bash; dialectsh-bash about 3.4 ms (was 4.5-4.7
  ms), and a dialectsh script start about 4 ms, 5.3 ms with one `run { }` (was 11-14 ms). These figures include about
  0.15-0.2 ms per start of the measuring driver itself, which was not subtracted. On the first machine, with the
  0.1 build, dialectsh-sh took about 8.6 ms (with a driver cost of about 0.6 ms).
- **Slower: shell loops.** The loop runs as Lua with full shell semantics. In the remeasurement dialectsh-sh took
  1.2 to 1.8 times as long as bash (1.4 times for the arithmetic loop) and 3.3 to 4.9 times as long as dash;
  dialectsh-bash took 1.8 to 2.7 times as long as bash. The same loop in dialectsh script is the fastest of all.
- **Slower: bulk text utilities.** On 100 MB, the bundled `grep` is about 11 times slower than GNU grep and the
  bundled `awk` (onetrue-awk) about 4 times slower than gawk (remeasured, above); `sed` and `sort` are about 3 times
  slower. When
  throughput matters, call the GNU tool by its full path (`/usr/bin/awk`): it then runs as an ordinary process.
- **`while read` on large files.** `read` takes a regular file in blocks in both frontends. In the remeasurement
  dialectsh-sh read the 100 MB file in 0.77 s against bash's 0.91 s, and dialectsh-bash took 1.6 s. A pipe or
  terminal is still read one byte at a time, as POSIX requires of `read`.
- **Memory.** The peak resident memory of the largest process was higher than dash's and bash's in most
  workloads, for example 8.4 MiB against 3.0 MiB for bash in the command substitutions, and 12.4 MiB against
  3.1 MiB in the pipelines; in the `configure` run all were about 29.5 MiB. It is not the sum over processes.
- The outputs and statuses of all completed runs matched the reference shells' and GNU tools'.

How to repeat a row: each shell workload is a POSIX script run as `SHELL workload.sh NAME`, inside
`nice -n 5 taskset -c 16-19 /usr/bin/time -v timeout -k 2 20 …` with `LC_ALL=C`, `PATH=/usr/bin:/bin` and limits of
`ulimit -v 4000000; ulimit -u 2000`. The loops are:

```sh
i=0; while [ "$i" -lt 100000 ]; do i=$((i + 1)); done; printf '%s\n' "$i"              # arithmetic
i=0; while [ "$i" -lt 10000 ]; do x=$(printf x); i=$((i + 1)); done                      # substitutions
i=0; while [ "$i" -lt 2000 ]; do printf 'alpha\nbeta\n' | grep alpha | wc -l; i=$((i + 1)); done  # pipelines
n=0; while IFS= read -r line; do n=$((n + 1)); done < log.txt; printf '%s\n' "$n"        # read loop
```

The 100 MB file has 100,000 lines of 1,000 bytes, every tenth containing `ERROR`. The startup row runs
`timeout 20 SHELL -c true` 1,000 times in sequence from a Python driver (`-c 'run { true }'` for dialectsh script).
Only dialectsh's own `grep`, `sed`, `awk`, `sort` and `uniq` ran under dialectsh; under dash and bash the same
names were GNU's.

The costs and limits of the design:

- **One address space is one fate.** A crash in any applet or library ends the whole session. This is why utilities
  run as threads only on evidence, and why parsers of complex file formats stay child processes.
- **Speed of shell code.** Starting work is cheap; running it is Lua, and startup itself is slow (see above).
- **Memory.** Each live strand holds its own Lua state with a copy of the shell state, so a script with many
  subshells alive at once uses more memory than under a forking shell. How much per strand has not been measured
  for 0.1.
- **Process-wide state.** Resource limits (`ulimit`) are process-wide in Linux, so dialectsh applies them to child
  processes only. `exec` puts them on the shell's own process, which becomes the program. A shell that goes on after a
  failed `exec` (a prompt, `shopt -s execfail`) first tries the program in a child that `ptrace(2)` stops before its
  first instruction, and takes the limits on only when it can start. Where that cannot be told, because a sandbox
  refuses `ptrace` for example, a failed `exec` leaves them on the shell and says so. Any other shell ends when its
  `exec` fails, and is not tried first: an `EXIT` trap that still runs then runs under the limits of `ulimit`. Time zone and locale are process-wide in libc; the utilities carry their own time-zone reader.
- **`$$` and `$PPID`**: `$$` is the one dialectsh process and `$PPID` its parent, in every subshell, because subshells are not processes.
- **Descriptor and directory paths.** For shell redirections the runtime maps `/dev/fd/N`, `/proc/self/fd/N` and
  `/proc/self/cwd` to the calling thread's entries under `/proc/thread-self`, including through symbolic links.
  Directory changes, bundled `chmod` and `touch`, and canonical paths from `readlink -f` and `realpath` use the
  same mapping. Bundled `mkdir`, `ln`, `mv`, `rm` and `sed -i` map the parent directories of entries they create,
  rename or remove. A final symlink is itself the entry renamed or removed. For hard links, `ln` maps both
  parents and links the source entry itself. `ln -s` stores the target as written unless given `-r`.
  Opening a regular file this way gives it a separate offset and honours `>>`. A descriptor duplication such as
  `>&3` shares the original offset.
- **Without `unshare`.** Where `unshare` is refused (some seccomp profiles), strands fall back to processes of the
  same binary, with weaker guarantees around timeouts and signals.
- **Not built.** An embedding API (a session process talking to a host program over a socket, which could ask the
  host about each policy decision) is design only.

## Supported platforms

dialectsh supports **Linux on x86_64 with glibc or musl**, built from source. Other systems and other architectures
are untested.

- **Kernel: Linux 5.8 or newer.** The core needs `unshare(CLONE_FILES | CLONE_FS)`, `memfd_create` with file
  seals, `getrandom` and `/proc/thread-self` (all in 3.17), and the file API's recursive delete checks mount ids with
  `statx` (5.8). `clone3`, `close_range` (5.9), `copy_file_range`, `renameat2` and `O_TMPFILE` are used when the
  kernel has them, with a fallback when it does not or when a seccomp filter refuses them. dialectsh uses no
  Landlock, seccomp or pidfd calls of its own. Kernels before 6.12 have not been tested.
- **C library: glibc 2.35 or newer.** Checked on 2026-12-11: the release build compiled and ran its smoke test with glibc
  2.35 (Ubuntu 22.04), 2.36 (Debian 12) and 2.44; it does not compile with glibc 2.31 (Ubuntu 20.04), whose headers
  lack `statx`'s mount id. 2.32 to 2.34 are untested. A binary needs at least the glibc version it was built
  against: `objdump -T build/dialectsh | grep -o 'GLIBC_[0-9.]*' | sort -V | tail -1` names it.
- **C library: musl.** With 0.1.1, the development, release and static release builds passed the checks (`t/check.sh`) on
  Alpine 3.21 and 3.22 (musl 1.2.5) with gcc and clang. `./build.sh -static` there gives one static executable
  that also runs on glibc systems. What differs with musl:
  - musl has no locale data: collation is in byte order in every locale, `printf "%'d"` does not group digits,
    but `strerror` texts are glibc's on every C library (one table in `core/compat.c`, linked over `strerror` and
    its variants, so curl and Lua's io use it too; "Input/output error" for EIO where musl says "I/O error").
  - strftime (`date`, bash's `printf %(...)T`, `\D{}` in prompts, awk, jq) is dialectsh's own, with glibc's output in the C
    locale: names are English in every locale, also with musl-locales installed (on glibc, `date`, `ls -l` and awk's
    `strftime()` follow `LC_TIME`, as GNU date, GNU ls and gawk do; see docs/behaviour.md).
  - iconv: musl's converters lack `//IGNORE` and UTF-7, and write UTF-16 big-endian without a byte order mark. A
    character the target encoding cannot hold, which musl would write as `*`, is an error with status 1 as with glibc
    (`iconv` converts one character at a time on musl to find it). `//TRANSLIT` is dialectsh's own on every C library
    (`core/iconv.c`), with one table in every locale (`core/translit.c`, generated from Unicode 17.0.0 and
    anyascii): `café` gives `cafe` under `LC_ALL=C` too (glibc: `caf?`), accents go as Python's NFKD
    idiom drops them, `ä` is `a` also under `de_DE` (glibc: `ae`), `ß` `ss`, `€` `EUR`, `½` `1/2` (after a digit with a blank, `1½` `1 1/2`, never the number `11/2`), `≠` `!=`, `①` `(1)`,
    `™` `(TM)`, Greek and Cyrillic are romanized (`Привет` `Privet`), and a character with no ASCII form (CJK, Arabic,
    emoji) is `?` with status 0. What the target holds stays: `ISO-8859-1//TRANSLIT` keeps `é` and `ß`. The table is
    also the dialectsh script's `s.toAscii()`. A build with `DSH_LOCALE=0` leaves it out: then only the combining marks
    and U+00C0 to U+017F (as their base letter) are transliterated, everything else is `?`.
  - jq's maths builtins use the C library's, as jq does, so some differ in the last digit from a glibc build.
    dialectsh script's and awk's `exp`, `log`, `sin`, `cos`, `atan2`, `pow` and the rest of spec/16 §6.2's list are
    correctly rounded and print the same digits on every C library (`hypot` keeps its own formula).
  - grep, sed and the other utilities, and bash's `=~`, match with dialectsh's own regex engine
    (`third_party/freebsd-regex`), not the C library's, so back-references and lines that are not valid UTF-8 match
    the same as on glibc.
  - Slim images such as Alpine's come without tzdata: named time zones then fall back to UTC until `tzdata` is
    installed.
  - Host names are resolved by musl's own resolver from `/etc/hosts` and `/etc/resolv.conf`, without NSS modules
    (systemd-resolved's `nss-resolve`, mDNS, LDAP, NIS). This matters most for the static build on a glibc system.
    musl queries all listed name servers at once and falls back to TCP for a large answer (musl 1.2.4 and later);
    with search domains, a name with fewer dots than `ndots` stops at a search domain that answers "no address"
    instead of trying the name as written, as glibc does.
- **Android (Bionic): compiles, not tested.** With the Android NDK (r30) dialectsh cross-compiles and links for
  x86_64 and aarch64 at API level 30 (Android 11), as a PIE or a static executable:
  `HOSTCC=gcc CC=$NDK/toolchains/llvm/prebuilt/linux-x86_64/bin/aarch64-linux-android30-clang ./build.sh`. It has
  not been run on Android, on a device or an emulator. API level 30 is the floor because the core needs
  `memfd_create` and `statx`; below API level 34 `dfs.copy` reads and writes instead of `copy_file_range`, and below
  33 `dd` cannot append to an inherited output. On Bionic the shell's `dotglob` patterns are matched by dialectsh's
  own walk (Bionic's `glob` has no `GLOB_PERIOD`), `realpath` and `ttyname` read `/proc/thread-self`, and fdsan is
  turned off for the process (a strand's descriptor table is its own). Bionic takes character classes, case
  and widths outside ASCII from ICU, which a static executable cannot load, so there they come from the bundled Unicode tables
  (`core/wctab.c`, build option `DSH_WCTAB`), with glibc's answers for classes and case.
- **Compiler:** a C11 compiler, gcc or clang, and a POSIX sh. Nothing else is needed to build.
- **Continuous integration** (`.github/workflows/ci.yml`) builds and checks on GitHub's Ubuntu 24.04 and 26.04
  runners, and in containers on Alpine 3.22 (musl: development, release and static builds), Ubuntu 22.04
  (glibc 2.35, the minimum) and openSUSE Tumbleweed (the newest glibc, gcc and clang). An Android job only compiles
  and links (release and static release builds for x86_64 and aarch64, API level 30); it runs no tests.
