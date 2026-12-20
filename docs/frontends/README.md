# Frontends

Each language dialectsh runs is a frontend: a compiler from that language to Lua (jq is an interpreter written in Lua), running on the shared runtime
(see [architecture.md](../architecture.md)). The binary picks the frontend from the name it was started under, so
`dialectsh-bash` is bash and a link named `bash` is bash too. `dialectsh --install-links DIR` makes the plain names
(`sh bash make just ninja jq task nu`) as links in `DIR`; `zsh`, which is early, is made only when named
(`dialectsh --install-links DIR zsh`). It never replaces a file that is not already such a link. Under a name it does not know (a copy called `dialectsh-0.1`), the binary runs as plain `dialectsh`, dialectsh script. `dialectsh --dialect NAME` picks a frontend by name
instead: `sh`, `dsh` (dialectsh script), `bash`, `zsh`, `nu`, `make`, `just`, `ninja`, `task` or `python`; any other name is
refused with that list. Put `--dialect NAME` or `--dialect=NAME` first; only `--untrusted[=2|3]` may come before it
(the level is set as `DSH_UNTRUSTED` sets it, and a frontend that cannot run untrusted refuses). The selected frontend
parses the remaining arguments as it does under its own name. For `make`, `task`, `nu`, `just` and `ninja`, the explicit form
`dialectsh --dialect NAME --dump TEXT` prints the compiled Lua without running the input. Omitting `TEXT`
is a usage error (status 2). An empty string counts as supplied text.

All frontends are **experimental** in 0.1. None is a drop-in replacement for its reference tool. The python frontend
is the newest and has no plain compatibility name (`python` is never made).

They share one aim: what is outside the supported subset is refused with a message, before anything runs where
possible, rather than approximated. Each page lists the refusals and the differences that are known; expect some
that are not.

Three things hold for every frontend, because of how dialectsh works:

- Commands such as `grep`, `sed` and `awk` are dialectsh's own versions (from toybox and onetrue-awk) running as
  threads, unless the first match on `PATH` is some other program. Their output differs from GNU's in places.
- `$$` is the one dialectsh process and `$PPID` its parent, in subshells too.
- A crash in a utility running as a thread ends the whole run.

**How to read the numbers.** A *differential case* runs one input under the reference tool and under dialectsh and
compares the results. Unless a page says otherwise, the cases were written by this project while building the
frontend. A full score on them means that those cases no longer find a difference, not that an arbitrary script
will run. Scores on a tool's own test suite or on a public suite are the stronger evidence, and they are usually lower.

Every number on these pages was measured on the 0.1 code and says how: the date, the reference version, the
build, the machine and the command. The sh and zsh numbers were measured on 2026-12-11 with the 0.1 release build in a Debian 13.8
container; the bash numbers were measured on 2026-12-15 on the GitHub runner of the compatibility repository; the python
numbers were measured on 2026-12-19 with the development build, after 0.1.0; the others were measured on 2026-12-13
with the development build on an openSUSE Tumbleweed host. The comparisons normalise temporary paths, and some compare only certain fields (a page says which). The
harnesses and the borrowed test suites are not in this repository; they are in a separate compatibility repository, [dialectsh/dialectsh-tests](https://github.com/dialectsh/dialectsh-tests).

| Page | Binary | Reference |
| --- | --- | --- |
| [sh](sh.md) | `dialectsh-sh` | POSIX sh |
| [bash](bash.md) | `dialectsh-bash` | GNU bash 5.3 |
| [zsh](zsh.md) | `dialectsh-zsh` | zsh 5.9, scripts only |
| [nu](nu.md) | `dialectsh-nu` | Nushell 0.117, a subset |
| [make](make.md) | `dialectsh-make` | GNU make 4.4.1 |
| [just](just.md) | `dialectsh-just` | just 1.59, a subset |
| [ninja](ninja.md) | `dialectsh-ninja` | ninja 1.13 |
| [task](task.md) | `dialectsh-task` | go-task 3, a subset |
| [jq](jq.md) | `dialectsh-jq` | jq 1.8 |
| [python](python.md) | `dialectsh-python` | CPython 3.13, a subset |

dialectsh script itself, the language of plain `dialectsh`, has its own page: [tour.md](../tour.md).
