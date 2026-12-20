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
| `DSH_UNTRUSTED` | Start untrusted: `1` or `2` selects level 2, `3` level 3. Empty means trusted; every other nonempty value fails with status 2. The command line takes `--untrusted` or `--untrusted=2` for level 2 and `--untrusted=3` for level 3; `--untrusted=1` is not accepted. | Trusted (unless a policy restricts the session). |
| `DSH_BLOCK_PATH` | Colon-separated absolute directories for extension block modules. Built-in block names always use the bundled library. | No extension directories. |
| `DSH_NOTRACE` | Nonempty other than `0` omits dialectsh script call traces from errors. | Include traces. |
| `DSH_INIT` | Interactive dialectsh script initialization file; empty disables it. | `$XDG_CONFIG_HOME/dialectsh/init.dsh`, or `$HOME/.config/dialectsh/init.dsh`. |
| `DSH_HISTORY` | Editor history file for dialectsh script and sh. Empty disables this file. Interactive bash uses `HISTFILE` separately. | `$XDG_STATE_HOME/dialectsh/history-NAME.jsonl`, or `$HOME/.local/state/dialectsh/history-NAME.jsonl`, per input mode. No state directory means no persistence. |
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
a policy's `R.net.proxy` takes precedence over both proxy and bypass variables.

`TZ` and local times need the system's time zone data (`/usr/share/zoneinfo`,
the `tzdata` package). An unknown zone falls back to UTC without a message, as
GNU `date` does.

## Prompt history

At the sh and dialectsh prompts, `history` lists commands including the current
entry. Each line starts with a right-aligned number (minimum five columns)
and two spaces, as in bash. `history N` shows the last N entries. `history -c`
clears the session list and restarts numbering, leaving the append-only file
alone. In sh, `fc -l` lists up to 16 previous commands.
