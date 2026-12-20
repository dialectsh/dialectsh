# Python (experimental)

The Python frontend compiles a subset of Python 3.13 to Lua 5.4 and runs it on dialectsh's C core.
It is experimental: an import succeeding does not mean every CPython API or behavior is supported.
The runtime and standard library are written in Lua; running a script does not start CPython.
Per-API limits are noted below.

## Run a script or use the prompt

From `proto/` after building, save and run this script:

```sh
printf 'import sys\nprint("hello", sys.argv[1])\n' > hello.py
build/dsh --dialect python hello.py Ada
```

Output: `hello Ada`. Select Python explicitly; a `.py` suffix alone does not select it.
The installed `dialectsh-python` name also selects Python. No plain `python` compatibility name is installed.

```sh
build/dsh --dialect python -c 'import json; print(json.dumps([i * i for i in range(4)]))'
printf 'print(6 * 7)\n' | build/dsh --dialect python
```

These print `[0, 1, 4, 9]` and `42`, respectively. `-m MODULE` runs a module;
`--check FILE` checks compilation without executing the file.

For the REPL, run `build/dsh --dialect python` at a terminal. Expressions display their value;
statements share globals. Finish compound statements with a blank line and exit with Ctrl-D or `exit()`.
Use `-i` to force interactive input on a pipe:

```sh
printf '6 * 7\nexit()\n' | build/dsh --dialect python -i
```

This prints `42` on stdout; the `>>> ` prompts go to stderr. `-i` selects interactive stdin;
it does not enter a prompt after running a script.

## What works

The language includes functions and closures, classes and metaclasses, decorators, comprehensions,
generators, context managers, exceptions and exception groups, pattern matching, f-strings,
arbitrary-precision integers and async/await syntax. These are subsets, not a promise of full 3.13 compatibility.

Native public standard-library modules are listed below, including submodules. This list comes from
`proto/lib/rt/python/mod/`, which the import loader uses as its registry (module initializers only); `builtins` is created separately.
Private compatibility modules and internal Lua helpers are omitted. Codec modules under `encodings`
are also generated on demand for supported codec names. Each module implements a subset.

`__future__` `abc` `argparse` `array` `ast` `asyncio` `atexit` `base64` `binascii`

`bisect` `calendar` `cmath` `codecs` `collections` `collections.abc` `concurrent` `concurrent.futures`

`configparser` `contextlib` `contextvars` `copy` `copyreg` `csv` `dataclasses` `datetime`

`dbm` `dbm.dumb` `decimal` `difflib` `dis` `doctest` `email` `email.errors`

`email.generator` `email.header` `email.headerregistry` `email.message` `email.mime` `email.mime.multipart` `email.mime.text` `email.parser`

`email.policy` `email.utils` `encodings` `encodings.aliases` `encodings.idna` `enum` `errno` `fileinput`

`fnmatch` `fractions` `functools` `gc` `genericpath` `getopt` `getpass` `gettext`

`glob` `gzip` `hashlib` `heapq` `hmac` `html` `html.parser` `http`

`http.client` `http.cookiejar` `http.cookies` `http.server` `importlib` `importlib.metadata` `importlib.resources` `importlib.util`

`inspect` `io` `ipaddress` `itertools` `json` `json.decoder` `json.encoder` `json.scanner`

`keyword` `linecache` `locale` `logging` `logging.config` `logging.handlers` `marshal` `math`

`mimetypes` `ntpath` `numbers` `operator` `os` `pathlib` `pickle` `pickletools`

`pkgutil` `platform` `posixpath` `pprint` `pydoc` `pyexpat` `queue` `random`

`re` `secrets` `select` `selectors` `shlex` `shutil` `signal` `site`

`socket` `socketserver` `sqlite3` `stat` `statistics` `string` `struct` `subprocess`

`sys` `sysconfig` `tarfile` `tempfile` `textwrap` `threading` `time` `traceback`

`types` `typing` `unicodedata` `unittest` `unittest.case` `unittest.mock` `unittest.util` `urllib`

`urllib.error` `urllib.parse` `urllib.request` `uuid` `warnings` `weakref` `xml` `xml.etree`

`xml.etree.ElementPath` `xml.etree.ElementTree` `xml.parsers` `xml.parsers.expat` `zipfile` `zipimport` `zlib` `zoneinfo`

## Limits

- C extensions (`.so` modules) do not load. Optional Lua replacements for `orjson`, `ujson`, `psutil`
  and `charset_normalizer` cover selected APIs; they do not enable arbitrary extension packages.
- There is no `multiprocessing` implementation.
- `threading`, `asyncio` and `concurrent.futures` are provisional and will be redesigned.
  Threads cooperate on one OS thread. Blocking operations can stall other tasks.
- Python is refused under `--untrusted` at every level and under `DSH_UNTRUSTED`.
- Tracing is partial, finalization is not deterministic reference counting, and bytecode, frame and AST
  compiler APIs are incomplete. Float rounding and traceback locations can differ from CPython.

Performance depends on the workload. The development benchmark runner is
`sh t/python/bench.sh build/dsh 3` (from `proto/`); it compares identical output and median elapsed
wall time against `python3.13`, including startup. Measurements for this documentation are below.

Development build on Linux x86-64 with CPython 3.13.16, on a shared host. Each case is the median of three
runs; times include process startup and are in milliseconds. Across the 16 workloads (not counting startup),
dialectsh took about 4.3 times as long as CPython (geometric mean).

| Workload | dialectsh | CPython | Ratio |
| --- | ---: | ---: | ---: |
| keys | 93.99 | 15.12 | 6.21× |
| lines | 144.13 | 24.03 | 6.00× |
| keywords | 84.09 | 15.28 | 5.50× |
| regex | 96.45 | 17.71 | 5.45× |
| objects | 93.54 | 17.72 | 5.28× |
| generators | 77.66 | 15.04 | 5.16× |
| positional | 73.15 | 15.68 | 4.67× |
| exceptions | 73.08 | 16.44 | 4.44× |
| json_io | 82.96 | 20.03 | 4.14× |
| containers | 82.38 | 20.19 | 4.08× |
| attributes | 82.80 | 21.55 | 3.84× |
| strings | 82.72 | 23.65 | 3.50× |
| iteration | 66.36 | 19.47 | 3.41× |
| calls | 81.64 | 25.22 | 3.24× |
| arithmetic | 91.27 | 28.43 | 3.21× |
| formatting | 63.75 | 23.55 | 2.71× |
| startup | 23.39 | 12.99 | 1.80× |

These are small end-to-end workloads, not general speed guarantees. The runner lives in
`proto/t/python/bench/`; rerun it on your machine for useful comparisons.

## Pure-Python packages

Use trusted source directories on `PYTHONPATH` or add them to the mutable `sys.path`.
Wheels must be unpacked: importing directly from a wheel is not the package workflow.
As in `t/python/packages.sh`, unpack trusted pure-Python wheels into
`$VIRTUAL_ENV/lib/python3.13/site-packages`; dialectsh adds that directory to `sys.path`.
This does not create a CPython environment or install dependencies. Supply dependency wheels too;
packages still need to use the supported language and library APIs.

Here is a minimal source package example, from `proto/`:

```sh
mkdir -p python-packages/greeting
printf 'message = "hello from a package"\n' > python-packages/greeting/__init__.py
PYTHONPATH="$PWD/python-packages" build/dsh --dialect python -c 'import greeting; print(greeting.message)'
```

Output: `hello from a package`. For a trusted pure-Python wheel at `greeting-1.0-py3-none-any.whl`, the equivalent setup is:

```sh
mkdir -p python-env/lib/python3.13/site-packages
unzip -qo greeting-1.0-py3-none-any.whl -d python-env/lib/python3.13/site-packages
VIRTUAL_ENV="$PWD/python-env" PYTHONNOUSERSITE=1 build/dsh --dialect python -c 'import greeting; print(greeting.message)'
```

With the same `greeting` source in that wheel, output is `hello from a package`.
The [package harness](../../proto/t/python/packages.sh) shows the exact layout and CPython comparisons.
There is no bundled pip workflow.

## Report a difference from CPython

Open an [issue](https://github.com/dialectsh/dialectsh/issues) with a small standalone script,
the exact command, dialectsh version/build type, OS, CPython 3.13 version, and both runs' stdout,
stderr and exit status. Remove secrets and include any required package names and versions.
Say what you expected and whether the same script works on CPython 3.13.

The development checks are `t/python/run.sh`, `t/python/syntax.sh` and
`t/python/differential.py`; the differential runner compares with CPython 3.13.
