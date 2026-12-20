<!-- SPDX-License-Identifier: MIT -->
# dialectsh documentation

dialectsh 0.1 is a research prototype. Start with the [README](../README.md) at the top of the tree: it says what
dialectsh is, how to build it and how to run its tests.

| Page | What it covers |
| --- | --- |
| [tour.md](tour.md) | A tour of dialectsh script, the Kotlin-like shell script language of plain `dialectsh`, with examples to paste and run |
| [library.md](library.md) | The dialectsh script library: the functions, methods and blocks that exist in 0.1 |
| [behaviour.md](behaviour.md) | The rules the languages share, and where 0.1 does not keep them yet |
| [architecture.md](architecture.md) | The one-process model, the runtime, the frontends, the hooks, and what the design costs |
| [frontends/](frontends/README.md) | One page per frontend (sh, bash, zsh, nu, make, just, ninja, task, jq, python): what works, what is refused, what differs |
| [ENVIRONMENT.md](ENVIRONMENT.md) | The environment variables dialectsh reads |

For Python scripts, start with the [experimental Python frontend](frontends/python.md): running files and
the REPL, available modules, package paths, limits and reporting CPython differences. It compiles a Python 3.13
subset to Lua; it is separate from dialectsh script.
