<!-- SPDX-License-Identifier: MIT -->
# Environment variables

The environment variables dialectsh 0.1 reads that a user may set. Their names
start with `DSH_`, an older short name of the project; **0.2 renames these to
`DIALECTSH_*`**. Unless noted, a setting is read from the process environment at
startup or when it is used, and applies to both development and release builds.
Empty and unset differ where the table says “set”. Like the rest of 0.1, none of
this is a stability promise.

## dialectsh's own settings

| Name | Meaning | Default (unset) |
| --- | --- | --- |
| `DSH_POLICY` | Path to a Lua policy loaded for the session; an unreadable nonempty path stops startup with status 125. dialectsh's own child processes inherit the session policy; what other programs do is outside it. | No policy. |
| `DSH_UNTRUSTED` | Start untrusted: `1` or `2`, the same. Empty means trusted; every other nonempty value fails with status 2 before anything runs. The command line takes `--untrusted` or `--untrusted=2`; `--untrusted=1` is not accepted. `3` asked for a level that was removed after 0.1.1: it is refused, and the message names what to use instead. An `sh` or `bash` that a shell of ours starts reads it from its own environment, as when it is started directly: `DSH_UNTRUSTED=1 sh -c ...` in a script gives a restricted shell. It does not restrict a single bundled utility that a trusted shell runs (`DSH_UNTRUSTED=1 ln a b`). A session that is already untrusted, or under a policy, cannot be loosened by it. | Trusted (unless a policy restricts the session). |
| `DSH_BLOCK_PATH` | Colon-separated absolute directories for extension block modules. Built-in block names always use the bundled library. | No extension directories. |
| `DSH_NOTRACE` | Nonempty other than `0` omits dialectsh script call traces from errors. | Include traces. |
| `DSH_INIT` | Interactive dialectsh script initialization file; empty disables it. | `$XDG_CONFIG_HOME/dialectsh/init.dsh`, or `$HOME/.config/dialectsh/init.dsh`. |
| `DSH_HISTORY` | Editor history file for dialectsh script and sh. Empty disables this file. Interactive bash uses `HISTFILE` separately. | `$XDG_STATE_HOME/dialectsh/history-NAME.jsonl`, or `$HOME/.local/state/dialectsh/history-NAME.jsonl`, per input mode. No state directory means no persistence. |
| `DSH_HISTSIZE` | Entries the editor history file keeps. When the file holds a quarter more, the shell rewrites it at start with the newest entry of each command in each directory. `0` keeps all. | `20000` |
| `DSH_NOCACHE` | Any nonempty value disables the compiled-script disk cache. Also checked in the shell's current variables. | Cache eligible trusted scripts in `$XDG_CACHE_HOME/dialectsh`, or `$HOME/.cache/dialectsh`; untrusted scripts never use it. |
| `DSH_STATS` | When set, print how many children, strands and applets were started, to stderr at exit. A final utility in `bash -c` counts along with earlier commands. In Bash mode, a direct background launch such as `sleep 1 &` counts as a child. A background shell group and a strand that falls back to a process each count as a strand. | Silent. |
| `DSH_NOFALLBACK` | Nonempty other than `0`: a built-in utility never hands a call it does not support (an option it lacks, `grep` with a GNU-only basic regular expression, `sort` under a collating locale in Bash mode) to the host's program of the same name; it fails with status 2 and a message naming the command and the option. Use it to check that a script runs the same where the host has no GNU tools (Alpine, a minimal system). The test suites run under it (`proto/t/fallback.sh`); `DSH_FALLBACK_ALLOW` (an allowlist file) and `DSH_FALLBACK_LOG` (a file that gets a line per hand-over) are for them. | Such a call goes to the next program of that name on `PATH` that is not dialectsh; with none, the built-in refuses it (status 2). Under a policy, it is refused unless the policy sets `R.hostfallback = true`. |
| `DSH_LIB` | Development build only: the runtime library directory. A release build ignores it and always uses its embedded library. | `../lib` relative to the binary. |

The XDG base variables count as unset when they are empty or not an absolute
path, as the XDG base directory rules say. dialectsh does not read the `dsh/`
directories that development versions used.

Other `DSH_*` names exist for development, testing, diagnosis and dialectsh's own
child processes. They are not part of the interface: do not set them. The build
script reads its own switches (`DSH_RELEASE=1` for a release build, and the
others that `proto/build.sh` describes); dialectsh itself does not.

## Other environment consumed by the runtime

| Names | Meaning / default |
| --- | --- |
| `PATH`, `HOME`, `USER` | Command search, home expansion/configuration, and the bash prompt's user fallback. Shell/frontends also read their normal compatible variables. |
| `HISTFILE` | Interactive bash reads and writes this history file (default `$HOME/.bash_history`). Empty disables the file. To disable both history files, set `export DSH_HISTORY= HISTFILE=` before starting the shell. |
| `TMPDIR` | Temporary files and capture spools; normally `/tmp` when unset. |
| `LC_ALL`, `LC_CTYPE`, `LC_COLLATE`, `LC_TIME`, `LANG` | Locale selection for text/utility operations, in the usual precedence. `LC_TIME` sets the month and day names, `%c %x %X %r %p` and the default format of `date`, the month names of `ls -l` and awk's `strftime()` on glibc builds (C names with musl or Bionic, or with a locale that is not installed). |
| `TZ` | Local time zone; unset uses `/etc/localtime`, and UTC without it (see below). |
| `XDG_CACHE_HOME` | Bash creates an explicit absolute cache directory if its parent exists. With an unset or relative value it uses an existing `$HOME/.cache`. Compiled scripts go under `dialectsh/` when the cache is usable. |
| `XDG_CONFIG_HOME`, `XDG_STATE_HOME` | Configuration and history bases, as above. |
| `XDG_RUNTIME_DIR` | just temporary directory preference before its other fallbacks. |
| `NO_COLOR` | When set, disables editor color. |
| `SSL_CERT_FILE`, `SSL_CERT_DIR` | HTTP system trust override: PEM file or directory of `.pem`/`.crt` files. Unset tries the compiled list of system CA bundles. |
| `http_proxy`, `HTTP_PROXY`, `https_proxy`, `HTTPS_PROXY`, `no_proxy`, `NO_PROXY` | HTTP proxy per URL scheme (lowercase takes precedence), with host bypass list. The startup values apply even to trusted scripts. With no proxy set, requests go directly to the host unless a policy supplies a proxy. |
| `NINJA_STATUS` | Ninja progress format; default `[%f/%t] `. |
| `JUST_DRY_RUN`, `JUST_QUIET`, `JUST_UNSORTED`, `JUST_NO_DEPS`, `JUST_YES` | just option defaults. Unset, empty, `0`, `false`, `no`, `off`, `n` are false (case-insensitive). All other values are true, including `f` and `F`. CLI options take precedence. |
| `JUST_JUSTFILE`, `JUST_WORKING_DIRECTORY`, `JUST_VERBOSE` | just file, working directory and verbosity defaults; unset uses normal file discovery/current directory/verbosity 0. |
| `JUST_COLOR`, `JUST_EVALUATE_FORMAT` | Supported values: `auto` or `never` for color (never colored), `just` for evaluation format. Other values are refused. |

The just subset also explicitly refuses unsupported option environment variables:
boolean `JUST_ALLOW_MISSING`, `JUST_DEFAULT_LIST`, `JUST_EXPLAIN`, `JUST_ONE`,
`JUST_TIME`, `JUST_TIMESTAMP` when true; and any set value for `JUST_CEILING`,
`JUST_DOTENV_COMMAND`, `JUST_DOTENV_FILENAME`, `JUST_DOTENV_PATH`, `JUST_GROUP`,
`JUST_INDENTATION`, `JUST_JUSTFILE_NAME`, `JUST_LIST_HEADING`, `JUST_LIST_PREFIX`,
`JUST_TEMPDIR`. Generic `getenv`/`env_var` calls read arbitrary requested names.
HTTP reads proxy, bypass and CA variables from the startup environment.
Changing them in a script leaves HTTP settings unchanged. For untrusted scripts,
a policy's `R.net.proxy` takes precedence over both proxy and bypass variables. Under a policy
with `R.cooperative = true` it has no effect. What a policy's address rules do through a proxy is in
[architecture.md](architecture.md#rules-for-http-rnet).

`TZ` and local times need the system's time zone data (`/usr/share/zoneinfo`,
the `tzdata` package). An unknown zone falls back to UTC without a message, as
GNU `date` does.

## Prompt history

At the sh and dialectsh prompts, `history` lists commands including the current
entry. Each line starts with a right-aligned number (minimum five columns)
and two spaces, as in bash. `history N` shows the last N entries. `history -c`
clears the session list and restarts numbering, leaving the append-only file
alone. In sh, `fc -l` lists up to 16 previous commands.

## Build settings for embedded shells

From `proto/`, run `DSH_SH=bash DSH_DEFAULT_PATH=/slot/bin:/usr/bin:/bin DSH_RELEASE=1 ./build.sh`
to compile both defaults into the binary. Either setting works independently.

* `DSH_DEFAULT_PATH` initializes the unexported PATH of sh and bash when the
  environment omits PATH. An inherited PATH wins even when empty. Command
  search and interpreter search for noexec scripts use that shell path.
  An existing absolute interpreter still takes precedence.
* `DSH_SH=bash` makes sh start in Bash POSIX mode even under `env -i`.
  The default is `sh`. At runtime `DIALECTSH_SH` takes precedence.
* `DSH_EXIT_JOBS=leave` or `wait` says what a script that ends does with its `&` jobs
  ([below](#when-a-script-ends-with-jobs-running)). At runtime `DIALECTSH_EXIT_JOBS` takes precedence.

Development builds keep custom settings in `shell-defaults` beside the executable.
For a smoke test build with `DSH_SH=bash DSH_DEFAULT_PATH="$PWD/build:/usr/bin:/bin" ./build.sh`
and run `sh t/shell-defaults.sh`.

`DSH_DEFAULT_PATH` also accepts run-time placeholders. Quote the value at build time:

```sh
DSH_DEFAULT_PATH='{env=APPU_FILES}/bin:{exedir}:{exedir}/..:/bin:/usr/bin' ./build.sh
```

`{exedir}` is the absolute directory of the invoked link, without resolving the
link to the binary. When the invocation name (argv[0]) is bare, as in
`execve("/slot/bin/sh", ["sh", ...])` or a lookup through PATH, the path given
to execve is used (`AT_EXECFN`, as GNU bash does), provided it still names the
running binary; only when it does not is the bare name searched in the inherited
PATH (or `/bin:/usr/bin` when absent). Relative invocation paths use the startup
working directory. If the invocation cannot be located, its entry is dropped.
`{env=NAME}` reads the startup environment; NAME uses ASCII letters, digits and
underscores and cannot start with a digit. An unset or empty variable drops the
whole colon-separated entry, including suffixes such as `/bin`. Expansion happens
once, before shell commands run; later assignments do not change this default.
Environment values may themselves contain colon-separated paths. Literal entries
and empty entries keep their existing meaning. Unknown placeholders stay literal.
An inherited PATH, including an empty one, takes precedence over this default.
The same expanded shell path serves command and noexec interpreter lookup.

With that template and `DSH_SH=bash`, run
`sh t/defaultpath-build.sh build/dialectsh` after a release build to check linked
and copied slots. The ordinary `t/check.sh` also checks template expansion and
noexec interpreter lookup without requiring a custom build.

Within a placeholder, `|` selects the first nonempty value, with an optional
literal slash suffix on each alternative. For example,
`DSH_DEFAULT_PATH='{env=APPU_FILES|exedir/..}/bin:/bin:/usr/bin'` uses
`/s/bin:/bin:/usr/bin` when `APPU_FILES=/s`, and the invoked link's parent
followed by `/bin:/bin:/usr/bin` otherwise. Suffixes are appended only after
selecting a nonempty value; paths retain literal `..` components. If all
alternatives are empty or unavailable, the whole entry is dropped. Values are
expanded once, so placeholder text inside an environment value stays literal.

After building with this alternative template, run
`sh t/defaultpath-alternatives-build.sh build/dialectsh` to check unset, empty,
and populated `APPU_FILES` values under a clean C-locale environment.

## When a script ends with jobs running

`DSH_EXIT_JOBS` is a build option for non-interactive sh and bash: `-c`, a script file, or a script on
standard input. Any other value than these two fails the build. The default is `leave` (`R.exitjobs` in
`proto/lib/runtime.lua`).

* `leave`: the shell exits at once, as other shells do. The jobs are processes and finish on their own,
  but the caller cannot tell when, and their statuses are lost.
* `wait`: the shell stays until its own `&` jobs have ended. The exit status is still the script's.

`DIALECTSH_EXIT_JOBS=leave` or `wait` in the environment chooses for one run, whatever the build. A script
can also assign it; its value when the script ends counts. Any other value is ignored.

With `wait`:

* The `EXIT` trap runs first, then the shell waits. So `trap 'kill $server' EXIT` still ends the server and
  the script. A trap that removes files the jobs use needs a `wait` of its own, as in bash. In dialectsh
  script `onExit` also runs before the wait for `.start()` jobs.
* It waits after every end but a signal: the last command, `exit N`, `set -e` or a fatal error.
* A signal ends the wait. Without a trap the shell dies of it and the jobs go on, as with `leave`. With a
  trap, the trap runs, every time, and the shell goes on waiting unless the trap calls `exit`.
* Pipes and sockets the script opened are closed before the wait, because a job may be waiting for that
  (`tee log <fifo & exec >fifo`). Files stay open, so a lock held through a descriptor is held until the jobs end.
* Not waited for: a job taken off with `disown` or marked with `disown -h`; one whose last command is `nohup` or
  `setsid`; a process that has a session of its own or ignores SIGHUP; a stopped job; a coproc; the jobs of a
  shell replaced by `exec`. If the shell itself ignores SIGHUP, ignoring it says nothing about a job.
* Only the shell itself waits. Its subshells, command substitutions and pipeline stages do not, so
  `(server &)` leaves the server running. Neither does a `sh` or `bash` that dialectsh starts for a command: a
  nested `sh -c`, a script (at a prompt too), one run by the bundled `xargs`, or a recipe of `dialectsh-make`.
  Two exceptions: under a policy or `--untrusted`, a nested shell that is itself a job (`sh -c 'server &' &`) waits;
  and under a policy with `R.cooperative = true`, so does one started again as a process because of its `DSH_UNTRUSTED`.
* A shell started by another program counts as one the user started, because it cannot tell the difference. Under GNU
  make, the system's `xargs`, `ssh` or Python's `subprocess` each such shell waits.

Interactive shells, zsh, make, just, ninja, task, nu, Python and dialectsh script are not affected by the option.

What waiting breaks: scripts written for other shells rely on the shell exiting at once.

* A script that starts a daemon with a plain `server &` and ends hangs its caller for as long as the server runs.
  This includes init scripts, CI steps and container entry points.
* `ssh host 'server >/dev/null 2>&1 &'` does not return when the login shell on the host is dialectsh.
* A recipe `server &` under GNU make with `SHELL` set to dialectsh blocks the build.
* Agents and tools that run `sh -c "server &"` and wait for the shell reach their time limit. One that then
  kills the process group ends the server too.
* A job that never ends (`while :; do ...; done &`) keeps the script alive. With a watchdog,
  `(sleep 600; kill $$) &`, a script that was done in a second stays for ten minutes and then dies of SIGTERM.

The ways out are `disown` (in sh too, where other POSIX shells have none), `nohup`, `setsid`, `(server &)`,
which works in every shell, and `DIALECTSH_EXIT_JOBS=leave` for a caller that cannot change the script.

`sh t/exitjobs.sh build/dialectsh` checks both values with any build. Add `leave` or `wait` as a
second argument to check the value it was built with too.
