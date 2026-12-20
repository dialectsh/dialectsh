# python

**Experimental.** `dialectsh-python` (or `dialectsh --dialect python`) runs a subset of Python 3.13 on dialectsh's
Lua runtime. It is the newest frontend, and the least settled.

```console
$ dialectsh-python script.py args
$ dialectsh-python -c 'import json; print(json.dumps({"n": [i * i for i in range(4)]}))'
{"n": [0, 1, 4, 9]}
$ printf 'print(6 * 7)\n' | dialectsh --dialect python
42
```

`--check FILE...` compiles without running, `-m MODULE` runs a module, and `PYTHONPATH` adds source directories.
No compatibility name `python` is made or answered to, not even by `--install-links`: only `dialectsh-python` and
`--dialect python` select it. With no script, command or module, a terminal gives the `>>>` prompt.
Use `-i` to get the prompt on piped input too. End a compound statement with a blank line. The frontend refuses
to run under `--untrusted` (any level) and under `DSH_UNTRUSTED`.

## What works

- The Python 3.13 language: classes and metaclasses, generators, coroutines, `async`/`await`, `match`, decorators,
  closures, f-strings, exceptions with groups and tracebacks, arbitrary-precision integers.
- A large part of the standard library, written in Lua for dialectsh (none of CPython's library ships): `os`,
  `sys`, `io` and `open`, `pathlib`, `subprocess`, `json`, `re`, `csv`, `sqlite3` (on the shell's SQLite),
  `decimal`, `fractions`, `datetime`, `collections`, `itertools`, `functools`, `dataclasses`, `typing`, `argparse`,
  `logging`, `unittest`, `email`, `tarfile`, `gzip`, `zlib`, `socket` and others. Every module is a separate file
  loaded on first import, so a script pays only for what it imports.
- Pure-Python packages from source directories on `sys.path`. For example, an installed `charset_normalizer`
  3.5.3 runs its own detection code using the encodings that dialectsh supports.

## What does not

- **No C extensions.** A package's `.so` modules do not load. A few popular ones have optional replacements written
  for dialectsh (`orjson`, `ujson`, `psutil`, `charset_normalizer`), which an import picks up in their place.
- **Threads and asyncio are provisional.** Python threads are cooperative green threads on one OS thread: they switch
  at locks, queues, joins and `time.sleep`, and blocking I/O other than the socket module's waits stalls all of them.
  `asyncio` runs on its own simple loop. Both will be redesigned.
- **Slower than CPython.** Startup of a script that imports `json`, `os`, `sqlite3` and `decimal` took about twice
  CPython's time, and an integer and dictionary loop about eight times (release build, measured 2026-12-19).
- Tracing (`sys.settrace`) is partial; there is no deterministic reference-count finalisation and no full bytecode,
  frame or AST compiler API. Float results can differ in the last bits, and traceback locations follow statements.

Outside the subset the aim is a `SyntaxError`, `ImportError` or `NotImplementedError` that names what is missing,
before anything runs where possible.

## How it was checked

The suites are in `proto/t/python`:

- `sh t/python/run.sh build/dialectsh` (in `t/check.sh`): smoke checks of the command line, imports, untrusted
  refusal, and one program per native module against its CPython 3.13 output.
- `sh t/python/syntax.sh build/dialectsh` (in `t/check.sh`): the accept/reject matrix of 522 grammar cases, plus 9
  checks of the compiler's limits, against CPython 3.13's recorded verdicts.
- `python3.13 -B t/python/differential.py --dialect build/dialectsh` (with `--generated 360 --seed 13` for
  generated cases): each program under CPython 3.13 and under dialectsh, comparing standard output byte for byte,
  the exit status and, for an uncaught exception, its class and frames. Needs CPython 3.13. It runs the 772 programs
  written for it (1,132 with the generated cases), and all of them match (measured 2026-12-19, development build).
