# dialectsh

**dialectsh: one process, many shells (experimental)**

dialectsh is an experiment: what does a shell look like when it does its own work in one process?

It runs sh, bash, zsh, nu, make, just, ninja, go-task and jq **in one process, on native threads**. A subshell, a
pipeline stage, a `$(…)` and a utility such as `grep`, `sed`, `sort` or `awk` is a thread with its own file
descriptor table and working directory, not a child process. Programs dialectsh does not ship, background jobs
(`&`) and a few utilities not yet cleared to run as threads are still real processes. Each of those languages but jq is a
frontend that compiles to Lua (jq is an interpreter written in Lua), and all of them share one runtime. On the same
runtime sits **dialectsh script**, a new shell script language with Kotlin's syntax, in which the shell never
re-reads a value as command text, and, as an experiment within the experiment, a subset of Python 3.13.

> **Status: 0.1, a research prototype. Linux x86_64 only, built from source.**
> Every frontend is experimental. dialectsh is not a drop-in replacement for any tool it imitates, and it is not a
> sandbox. 0.2 will replace 0.1 as a whole and will change names, interfaces and the script language. Read it and
> try it; do not depend on it.

```console
$ strace -f -e trace=execve -o trace.txt dialectsh-sh -c 'seq 1000 | grep 7 | sort -n | tail -1'
997
$ grep -c 'execve(' trace.txt
1
```

One `execve`: the shell itself. `seq`, `grep`, `sort` and `tail` ran as threads inside it. The same command under
bash makes five.

## Why it might interest you

- **Starting work is cheap.** A thread with its own descriptor table starts faster than a process, so scripts that
  call many small utilities gain the most. Shell code itself runs as Lua, and tight loops lose. Both sides are
  measured (see below).
- **Fork semantics come from the kernel, not from a rewrite.** `unshare(CLONE_FILES | CLONE_FS)` gives a thread a
  private descriptor table and working directory. So the bundled C utilities keep their ordinary `open`, `read` and
  `chdir`, stages are joined by real kernel pipes, and in-process stages mix freely with external programs.
- **One runtime serves eleven languages.** A frontend is a parser and a compiler to Lua text, and `--dump` prints what
  it produced (jq is the exception: an interpreter written in Lua; zsh does not take `--dump` yet). Words, pipelines, jobs, redirections and the utilities are shared. A Makefile recipe, a justfile
  line and a ninja command all run in the same process on the same sh, and `jq` is the same engine in every shell.
- **Commands of every language reach the same hooks.** After expansion, the commands of every language, including
  a nested `sh -c`, `xargs`, `find -exec` and make recipes, pass the same policy hooks. A hook can log or refuse
  them; what else it may do depends on the kind of event. That is useful for audit logs. It is not a dry run (a
  redirection has already opened its file) nor a security boundary, and it does not see what an external program does inside itself (see
  [Limitations](#limitations)).
- **A script language built for commands.** dialectsh script has exact numbers, lists, maps and data classes.
  Commands, SQL, regexes, jq and awk live in blocks, and script values enter a block as bound arguments or
  parameters, never as text.

In the measured workloads, dialectsh-sh ran command substitutions and short pipelines faster than bash, and faster
than dash on one of the two machines; results differ by frontend and workload. Startup, shell arithmetic loops and the bundled text utilities on large files are slower. The measured
numbers, with the machine and the method, are in [docs/architecture.md](docs/architecture.md#what-it-costs-and-what-it-saves).

## Try it

You need a POSIX sh and a C11 compiler (gcc or clang, with the assembler and linker it uses) and the C library
headers. No make, no bison and no other interpreter. The build's own tools are written in Lua and run on the bundled Lua.

| Distribution | Packages | For the tests, also |
| --- | --- | --- |
| Debian 13, Ubuntu 24.04 | `apt install --no-install-recommends gcc libc6-dev` | `git tzdata` |
| Fedora 43, 45 | `dnf install gcc` (brings `glibc-devel`) | `git` |
| Alpine 3.21, 3.22, 3.25 | `apk add build-base linux-headers` | `git tzdata` |
| Arch Linux | `pacman -S gcc` | `git diffutils` |

At run time, local times need the system's time zone data (`tzdata`, which slim container images leave out).
Without it, or for a `TZ` it does not know, dialectsh uses UTC without a message, as GNU `date` does. The `strace`
example above needs `strace`.

```sh
git clone https://github.com/dialectsh/dialectsh   # or unpack a source archive from GitHub
cd dialectsh/proto
./build.sh                       # development build: build/dialectsh and the dialectsh-NAME links
export PATH=$PWD/build:$PATH
```

With 0.1.1, both kinds of build were checked in fresh Debian 13, Ubuntu 24.04, Fedora 43 and 45, Alpine 3.22 and 3.25 and Arch
Linux containers with only these packages added. Build time depends on the machine and the compiler.

**dialectsh script.** Numbers are exact, and commands go inside `run { }`:

```console
$ dialectsh -c 'println((1..10).filter { it % 2 == 0 }.sum(), 7 / 2, 0.1 + 0.2 == 0.3)'
30 3.5 true
$ dialectsh -c 'println(run { seq 1 100 | grep 7 | sort -rn }.lines().take(3))'
[97, 87, 79]
```

A value is one argument (a list gives one argument per element). It is never pasted into the command text, so
there is no quoting to get wrong. Only a command told to run text as code, such as `sh -c $code`, reads it as code:

```console
$ cat demo.dsh
val name = "a b; rm -rf ~"
run { printf '[%s]\n' $name }
$ dialectsh demo.dsh
[a b; rm -rf ~]
```

Where sh would quietly do something else, dialectsh script stops and says what to write. Here no file matches, and
sh would hand `rm` the pattern `*.tmp` itself (or, from an empty variable, run a bare `rm`):

```console
$ cat empty.dsh
val files = glob("*.tmp")
run { rm $files }
$ dialectsh empty.dsh
empty.dsh:2: argument 1 of rm is an empty list; for 'maybe nothing' write ${x?}
```

Other languages are blocks, and they take values the same way:

```console
$ cat mix.dsh
sql { create table t(word text, n int) }
for (w in run { printf 'pear\nfig\napple\n' }) sql { insert into t values ($w, ${w.length}) }
val rows = sql { select word, n from t where n > ${3} order by n }
println(rows)
println(jq(rows) { map(.word) | join("+") })
$ dialectsh mix.dsh
[[word: pear, n: 4], [word: apple, n: 5]]
[pear+apple]
```

**The other frontends** are the same binary under other names:

```console
$ dialectsh-bash -c 'declare -A m=([x]=1 [y]=2); echo "${#m[@]} keys, BASH_VERSION=$BASH_VERSION"'
2 keys, BASH_VERSION=5.3.0(1)-release
$ echo '{"a":[1,2,3]}' | dialectsh-jq '.a | add'
6
$ dialectsh-nu -c '[3 1 2] | sort | each {|x| $x * 10 } | to json -r'
[10,20,30]
$ dialectsh-make --version | head -n 1
dialectsh 0.1.6 (GNU make 4.4.1 compatible)
```

Next: [a tour of dialectsh script](docs/tour.md), or [how it works](docs/architecture.md).

### Run the tests

The bundled tests run from `proto/`, the directory you built in, against a development or a release build:

```sh
t/check.sh                       # tests build/dialectsh; or t/check.sh path/to/dialectsh
```

It prints one line for each suite and at the end a line with their numbers (`ok=`, `bad=`, `skip=`): `bad=0` means that
all passed. It takes a few minutes, and a failed suite's log is in `check-logs/` beside the tested binary (`build/check-logs/` for the default `build/dialectsh`), or in the directory named by `CHECK_LOGS`. Besides the build packages, the tests need the usual
base utilities of a distribution (`timeout`, `mktemp`, `awk`, `sed`, `diff`, `cmp`), `git` for the interactive-prompt suite,
and `tzdata` for the time zone cases (the table's last column). One suite, the comparison with recorded GNU output, needs
Python 3 and is skipped without it.
They were run on Debian 13, Ubuntu 22.04, Alpine 3.22 and openSUSE Tumbleweed.

### Builds and names

```sh
./build.sh                       # development build
DSH_RELEASE=1 ./build.sh         # release build
DSH_RELEASE=1 DSH_HARDEN=1 ./build.sh   # the same with hardening flags (docs/hardening.md)
```

The development build reads its Lua runtime from `lib/` beside the build directory, so an edit there takes effect
without a rebuild. The release build carries the runtime inside the executable and is a single file. It runs on another Linux x86_64 system whose glibc is at least as new as the build machine's; it still
uses that system's C library, time zone data and CA certificates.

On a musl system such as Alpine, `DSH_RELEASE=1 ./build.sh -static` makes a statically linked release build. It
needs no C library at run time and runs on any Linux x86_64 system with Linux 5.8 or newer, glibc or musl; it still
reads that system's time zone data and CA certificates. It resolves host names with musl's own resolver, which reads
`/etc/hosts` and the name servers in `/etc/resolv.conf` but not the system's NSS modules: names that only
systemd-resolved's `nss-resolve`, mDNS (`.local`), LDAP or NIS know do not resolve. (A system whose
`/etc/resolv.conf` points at systemd-resolved's local server, as Ubuntu's does, still resolves through it.)

`./build.sh` makes `build/dialectsh` and hard links to it, one per frontend: `dialectsh-sh`, `dialectsh-bash`,
`dialectsh-zsh`, `dialectsh-nu`, `dialectsh-make`, `dialectsh-just`, `dialectsh-ninja`, `dialectsh-task`,
`dialectsh-jq` and `dialectsh-python`. The name picks the language; plain `dialectsh` runs dialectsh script, and so does a
copy with a version in its name, such as `dialectsh-0.1`. Under the name of a bundled utility it runs that utility, and
under any other name it stops with `not found` (status 127). `dialectsh --dialect NAME` picks a frontend other than jq by name. A
development build also keeps the old names the tests use, `dsh` (sh), `dsh-sh`, `dsh-dsh` (dialectsh script only), `dsh-make` and
`dsh-just`; with `build/` early on `PATH`, `dsh` hides Debian's `dsh` package. A release build makes none of them. To experiment with a frontend
under the tool's own name, ask for symbolic links in a directory of your choice:

```sh
mkdir -p ~/dialectsh-bin && build/dialectsh --install-links ~/dialectsh-bin bash make
```

With no names it makes every compatibility name except `zsh`, which is early and made only when named
(`--install-links ~/dialectsh-bin zsh`). This never replaces a file that is not already a link to dialectsh. Under most of these names `--version` still
names dialectsh first (`dialectsh 0.1.6 (GNU bash 5.3 compatible)`); as `jq`, `nu` and `ninja` it prints the reference
tool's version string, which tools that call them parse. `DIALECTSH_VERSION` is set at startup as a shell variable (not exported) in sh, bash, zsh and make, so that a script can
tell where it runs.

### Install

Build a release binary and install it with the POSIX shell installer:

```sh
DSH_RELEASE=1 ./build.sh
PREFIX="$HOME/.local" sh ./install.sh
```

`install.sh [BINARY]` defaults to the `build/dialectsh` beside it and `PREFIX=/usr/local`. It refuses a development
build, copies the binary to `$DESTDIR$PREFIX/bin` and creates relative `dialectsh-NAME` links for every name reported by
`dialectsh --list-frontends`, including Python when available. It prints each installed file and link.
For packaging, use `DESTDIR=/path/to/staging PREFIX=/usr sh ./install.sh`; the links remain valid after staging.
It refuses existing binaries, non-links and links to other targets before installing anything; remove the old
installation explicitly before reinstalling. It never installs plain names such as `sh` or `python`.

Do not copy a development build: it reads `lib/` beside its build directory and, copied elsewhere, stops with
`.../lib/runtime.lua: No such file or directory`. A symbolic link to it works (`ln -s $PWD/build/dialectsh ~/.local/bin/`),
since links are resolved to find `lib/`.

## Frontends

All frontends are **experimental**. Each one was measured against its reference tool or a public test suite, and
the table says how. Three cautions about reading it:

- Most "differential cases" are cases this project wrote. A full score on them means that those cases no longer
  find a difference. It does not mean that an arbitrary script will run.
- The comparisons normalise temporary paths, and some compare only certain fields; each frontend page says what
  is compared.
- No number here is a claim that a frontend can replace the tool.

`dialectsh-nu` is experimental in 0.1 and covers a [subset of Nushell](docs/frontends/nu.md).

The experimental [Python frontend](docs/frontends/python.md) compiles a Python 3.13 subset to Lua 5.4.
Select it with `--dialect python` or the installed `dialectsh-python` name; no plain `python` name is made.
The guide covers scripts, the REPL, available standard-library modules, pure-Python wheels and `sys.path`,
measured performance, and reporting differences from CPython. C extensions and multiprocessing are unsupported.
Threading, asyncio and concurrent.futures are provisional. Python is refused under `--untrusted`.

| Binary | Reference | Measured with 0.1.2, unless it says otherwise |
| --- | --- | --- |
| `dialectsh` | dialectsh script (no reference exists) | the language's own tests (run `sh t/dsh/run.sh` for current counts) |
| `dialectsh-sh` | POSIX sh | 2,038 of 2,213 POSIX-level cases (92.1%) from three public suites (FreeBSD sh, Oils, mksh); 0.1.0 passed 79.2%. On the same cases, measured with 0.1.0: dash 81.2%, busybox ash 80.4%, mksh 85.7% |
| `dialectsh-bash` | GNU bash 5.3 | 272 of 281 differential cases match bash in output, errors, status and files left behind (the 9 others depend on process numbers, resource limits, or the locale and tools of the machine); 67 of the 83 drivers of bash's own test suite |
| `dialectsh-zsh` | zsh 5.9, scripts only | 89 of the 93 published differential cases ([its page](docs/frontends/zsh.md) has the count for all 262); 1,314 of the 2,110 tests in zsh's own suite, run one at a time through an adapter, where zsh itself passes 1,387. Early: scripts only |
| `dialectsh-nu` | Nushell 0.117, a subset | 1,441 of 1,441 tests of nu-conformance, a community test suite for the nu language, run unmodified |
| `dialectsh-make` | GNU make 4.4.1 | 108 of 108 differential cases; 131 of the 136 scripts of GNU make's own test suite; builds Lua, LPeg, zlib, zstd and onetrue-awk from their own Makefiles with the same result as GNU make |
| `dialectsh-just` | just 1.59, a subset | 883 of 883 differential cases against recorded results (4 of them differ where the system's sh is bash, in the message and status for an unset variable); 92 of 92 cases outside the subset are refused |
| `dialectsh-ninja` | ninja 1.13 | 77 of 77 differential cases, including the `.ninja_log` (each output's command hash); builds zlib, zstd and PCRE2 set up by CMake |
| `dialectsh-task` | go-task 3, a subset | 193 of 193 differential checks |
| `dialectsh-jq` | jq 1.8 | 629 of 629 jq compatibility cases match. Of 603 differential cases, 596 match, 5 are refused and 2 are known differences |
| `dialectsh-python` | CPython 3.13, a subset | 1,417 of 1,417 differential programs written for it and 360 of 360 generated ones match CPython 3.13 in output, exit status and an uncaught exception's class and frames; 530 of 531 grammar cases get CPython's accept or reject verdict. In 57 modules of CPython's own `Lib/test`, 13,260 tests pass, 288 fail or end with an error and 1,590 are skipped |

A differential case runs the same input under the reference tool and under dialectsh and compares what comes out.
Each frontend has a page that says what works, what is refused and what is known to differ:
[docs/frontends/](docs/frontends/).

## Limitations

- **Linux x86_64 with glibc 2.35 or newer or with musl, on Linux 5.8 or newer.** It was tested on kernel 6.12 and
  newer, with glibc 2.35, 2.36 and 2.44, and with musl on Alpine 3.21 and 3.22, including a static build (see
  [supported platforms](docs/architecture.md#supported-platforms), which also lists what differs on musl).
- **Not a sandbox, and no security claims.** The policy hooks and the restricted mode (`--untrusted`) are
  experimental aids for audit and for cooperative control of well-behaved code. The in-process work shares one
  address space. dialectsh's own child processes inherit the policy, but what an external program does inside
  itself is outside the hooks, which see only its start. Run untrusted code under an OS sandbox.
- **One crash ends everything.** A fault in a bundled utility running as a thread, or in a bundled library, ends the
  whole session, because they share one process.
- **Not a drop-in replacement.** The frontends cover the measured subsets above. Outside them the aim is to refuse
  with a message that says what is not supported, but some differences are silent.
- **The bundled utilities are not GNU's.** They come from toybox, onetrue-awk and this project. Most of them follow the
  GNU tools' options, output and messages, checked on recorded cases; an option they lack goes to the system's program
  of that name, or fails with a message. Bundled `sort` compares text in byte order, as bundled `join` expects.
  Outside the C locale family, Bash mode uses the system's `sort` when it comes first on `PATH`.
- **Shell loops are slower, and subshells are heavy.** A shell loop takes 1.2 to 1.8 times as long as in bash in
  dialectsh-sh and 1.8 to 2.7 times in dialectsh-bash, and 3 to 5 times as long as in dash
  (see [the measurements](docs/architecture.md#what-it-costs-and-what-it-saves)). A live subshell holds its own copy of the shell state, so many live subshells use more memory
  than under bash; how much per subshell has not been measured for 0.1.
- **Startup is slower than dash's or bash's.** One `sh -c true` takes about 1.7 ms, bash mode 3.4 ms and a dialectsh
  script 4 to 5 ms, against 0.2 ms for dash and 0.45 ms for bash on the same machine.
- **Background jobs are processes.** A job started with `&` is a real process (the program itself for a single external command, otherwise the same binary), so that it has a
  real pid and takes signals as any process does. Only work the shell waits for runs as threads.
- **Interactive use is partial.** The dialectsh prompt, sh and bash have a line editor. zsh and nu run scripts
  only. sh has job control for single external commands, not for pipelines. bash has no programmable completion at the
  prompt.

## Documentation

- [docs/tour.md](docs/tour.md): a tour of dialectsh script, with examples to paste and run.
- [docs/library.md](docs/library.md): the dialectsh script library.
- [docs/behaviour.md](docs/behaviour.md): the rules the languages share, and where 0.1 does not keep them yet.
- [docs/architecture.md](docs/architecture.md): the one-process model, the runtime, the frontends, the hooks, and
  what the design costs.
- [docs/frontends/](docs/frontends/README.md): one page per frontend.
- [docs/ENVIRONMENT.md](docs/ENVIRONMENT.md): the environment variables dialectsh reads.
- [docs/hardening.md](docs/hardening.md): hardened builds and sanitizer builds.
- [CHANGELOG.md](CHANGELOG.md): what changed in each release, and the known issues.
- [CODE-SHAPE.md](CODE-SHAPE.md): how the sources are laid out, and the gate that keeps them so
  (`proto/t/shape.sh`).

Comments in the source cite the language and design specs (`spec/`); they are not published yet.

## What comes next

0.1 shows the idea: one process, one runtime, many languages. 0.2 will replace it as a whole, with breaking changes.
The work planned for it:

- Harden the core: cancellation, limits, and containing a crash.
- Move more utilities from child processes to threads, where measurement shows a gain.
- Extend each frontend where real scripts need it, checking each change against the reference tool.
- Settle dialectsh script's library and numeric types, then add imports between files.

## Feedback and contributions

0.1 takes no outside contributions; the project is moving fast. Feedback is very welcome through
[GitHub issues](https://github.com/dialectsh/dialectsh/issues). To report a security problem, see
[SECURITY.md](SECURITY.md).

- Source: [github.com/dialectsh/dialectsh](https://github.com/dialectsh/dialectsh)
- Website: [dialectsh.github.io](https://dialectsh.github.io)
- Compatibility test suites against the reference tools:
  [github.com/dialectsh/dialectsh-tests](https://github.com/dialectsh/dialectsh-tests)

## Authors

dialectsh is written by Jan Kotek. It is developed with AI coding agents, which write much of the code, tests and
documentation under his direction and review.

## Licence

dialectsh is MIT-licensed (`LICENSE`). It bundles Lua, toybox, onetrue-awk, PCRE2, zlib, zstd, bzip2, SQLite, curl and
mbedTLS under their own permissive licences, and adapts some code and data from other projects (listed in
`THIRD-PARTY.md`). The licence texts are collected in `THIRD-PARTY-NOTICES.md`, and the source files keep their
notices. Some of
dialectsh's own code was first written by its author for Appubox, an unpublished project of his, and is under the
same MIT licence (see `THIRD-PARTY.md`).
