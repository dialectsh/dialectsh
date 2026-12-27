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

These print `[0, 1, 4, 9]` and `42`, respectively. `--check FILE` checks compilation without executing the file.

`-m MODULE` runs your own modules and packages (one with a `__main__.py`) and, of the standard library, `calendar`,
`gzip`, `json.tool`, `sqlite3`, `unittest` and `uuid`. The other modules can be imported but not run: `-m http.server`,
for example, says that it is not supported and ends with status 1.

`__file__` of the program is absolute: the working directory at the start and the path as typed, as in CPython. A
directory or a zip archive as the program is refused; run its `__main__.py`.

Use `-X int_max_str_digits=640` to set the decimal conversion limit, or
`-E` to ignore PYTHONINTMAXSTRDIGITS and PYTHONPATH. A neighboring executable
`dialectsh-python` link to the same binary supplies `sys.executable`.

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

`bisect` `bz2` `calendar` `cmath` `codecs` `collections` `collections.abc` `concurrent` `concurrent.futures`

`configparser` `contextlib` `contextvars` `copy` `copyreg` `csv` `ctypes` `dataclasses` `datetime`

`dbm` `dbm.dumb` `decimal` `difflib` `dis` `doctest` `email` `email.errors`

`email.generator` `email.header` `email.headerregistry` `email.message` `email.mime` `email.mime.multipart` `email.mime.text` `email.parser`

`email.policy` `email.utils` `encodings` `encodings.aliases` `encodings.idna` `enum` `errno` `fileinput`

`fnmatch` `fractions` `functools` `gc` `genericpath` `getopt` `getpass` `gettext`

`glob` `gzip` `hashlib` `heapq` `hmac` `html` `html.entities` `html.parser` `http`

`http.client` `http.cookiejar` `http.cookies` `http.server` `importlib` `importlib.metadata` `importlib.resources` `importlib.util`

`inspect` `io` `ipaddress` `itertools` `json` `json.decoder` `json.encoder` `json.scanner`

`keyword` `linecache` `locale` `logging` `logging.config` `logging.handlers` `lzma` `marshal` `math`

`mimetypes` `ntpath` `numbers` `operator` `os` `pathlib` `pickle` `pickletools`

`pkgutil` `platform` `posixpath` `pprint` `pwd` `pydoc` `pyexpat` `queue` `random`

`re` `resource` `secrets` `select` `selectors` `shlex` `shutil` `signal` `site`

`socket` `socketserver` `sqlite3` `stat` `statistics` `string` `struct` `subprocess`

`sys` `sysconfig` `tarfile` `tempfile` `textwrap` `threading` `time` `traceback`

`types` `typing` `unicodedata` `unittest` `unittest.case` `unittest.mock` `unittest.util` `urllib`

`urllib.error` `urllib.parse` `urllib.request` `uuid` `warnings` `weakref` `xml` `xml.etree`

`xml.etree.ElementPath` `xml.etree.ElementTree` `xml.parsers` `xml.parsers.expat` `zipfile` `zipimport` `zlib` `zoneinfo`

## Limits

- C extensions (`.so` modules) do not load. Optional Lua replacements for `orjson`, `ujson`, `psutil`
  and `charset_normalizer` cover selected APIs; they do not enable arbitrary extension packages.
- `ctypes` handles Python-owned character and integer buffers. Raw pointers and
  calls to external libraries are unavailable.
- There is no `multiprocessing` implementation.
- `socket.getaddrinfo` looks nothing up: it returns the host as it was given, a name too, as one stream address. The
  name is resolved when the socket connects.
- `shutil.copystat` and `copy2` copy the extended attributes, the ACL among them, and leave out what the destination
  cannot have, as CPython does. When the ACL is lost that way, the copy also gets no rights for its group: the group bits
  of such a file's mode are the ACL's mask, and CPython sets them. Under a policy that refuses to read the source,
  `copystat` copies the times and the mode, by the same rule, and no attribute; it says nothing.
- `mimetypes` knows the types of CPython 3.13, and more: the office formats, fonts and newer sound, picture and film
  formats. It reads `/etc/mime.types` and the other `knownfiles`, as CPython does.
- `lzma` reads XZ and single-filter raw LZMA2 streams. Its writer emits uncompressed
  blocks. Legacy .lzma files and filter chains are unsupported.
- `bz2` and `lzma` raise an error for a damaged stream that follows another one in the same file, also when its first
  bytes are damaged. CPython ignores it, and its data is lost without a word. Zero bytes after a bzip2 stream, and in a
  multiple of four after an XZ stream, are padding, and another stream may follow; CPython loses that one, and refuses
  zero bytes at the end of an XZ file. Any other bytes after an XZ stream are an error; after a bzip2 stream they are
  ignored, as CPython does.
- `zipfile` reads and writes stored and deflated members only.
- XML: the grammar inside `<!ELEMENT>`, `<!ATTLIST>`, `<!ENTITY>` and `<!NOTATION>` is not checked, and an entity whose
  value holds markup counts as undefined. Declarations after a reference to an external parameter entity (`%p;`) are
  read; expat leaves them out. The rest of a document must be well-formed. As in expat, entities may add 8 MB of text to
  a document, and more only up to a hundred times what was read of it; a default of an attribute counts as 10 bytes.
- `ExternalEntityRefHandler` is called for an entity outside the document, but a parser that
  `ExternalEntityParserCreate` makes reads a whole document, with one root and namespaces of its own, not a part of one.
- `email` keeps the lines of a folded header apart by a newline also when the message has CR and LF.
- Very long source, usually written by a program, has these limits: the body of one function or module holds from about
  4,600 loops or 9,000 `if`-`else` statements to 32,000 assignments, by their kind; 3,900 conditional expressions and 990
  lambdas can stand in each other; one comprehension has at most 39 `for` and 3,900 `if` clauses. More is a
  `SyntaxError`. Long `elif`, `and`, `or` and `+` chains compile as far as CPython takes them.
- `marshal` accepts data and a small subset of constant-return code objects.
- `signal.signal` takes every signal a handler can have, except the real-time signal `SIGRTMIN+3`, which dialectsh uses
  itself: `ValueError: signal 37 is not supported`. A handler runs between two statements, or when it interrupts a
  wait: `sleep`, `select`, a read, a write, or a wait for a process, which then goes on. `alarm`, `pause`, `sigwait`,
  `pthread_sigmask`, `set_wakeup_fd` and the `Signals` enumeration are missing; `setitimer(ITIMER_REAL, ...)` works.
- Real-time interval timers run at Python checkpoints and during supported waits.
  They cannot interrupt arbitrary native calls.
- `ast.parse` and `ast.walk` expose the supported grammar. Code metadata and
  `dis.get_instructions` cover simple instruction layouts only.
- `dbm.dumb` writes a new `.dir` beside the old one and renames it, so a program that is killed leaves the old state, and
  perhaps a directory `.dsh.XXXXXXXX`. Only where the program may not make files in that directory is `.dir` written in
  place, and a kill at that moment can damage it. Of several handles or programs that write one database, the last wins,
  with whole values; `open()`, `sync()` and `close()` wait up to 30 seconds for another one and then raise
  `TimeoutError`. The handle keeps its changes then, and `sync()` or `close()` can be called again. Opening with `r` can
  end so too, when a very large database is written again and again without a pause: a reader starts anew each time the
  index changes while it reads. Each save waits until the data is on the disk (`fdatasync`), which takes a few
  milliseconds: 10,000 small databases took 29 seconds, and 1.9 with dialectsh 0.1.5. CPython
  and dialectsh up to 0.1.5 do not take part in that lock, and some file systems have none: when two write at the same
  moment there, values can be mixed. Under a policy only `.dat` and `.dir` are asked about, and there is no `.bak`.
- `sqlite3` refuses `ATTACH` and `VACUUM INTO` a file. `VACUUM` needs about as much memory as the database is large.
- A database in WAL mode is opened alone: while another program or connection has it open, statements fail with
  `database is locked`, and others are kept out until the connection closes. `close()` is the sure way; a connection
  that was only dropped is closed when another one of the same script needs the database, or at the end of the script.
  Such a database cannot be opened with `mode=ro`, and `PRAGMA journal_mode=wal` changes a database only after
  `PRAGMA locking_mode=exclusive`.
- An exception in a collation comes out of `execute()`, and the statement changes nothing. CPython ignores the exception
  and takes the two values for equal. An open transaction stays as it was before the statement, which in a transaction
  first runs to its end. On a connection with a collation, the rows that a half-read `RETURNING` statement has left are
  read into memory before the next statement that writes. In autocommit mode the first statement commits then.
- A signal can interrupt an SQL statement, which then raises `OperationalError: interrupted`. CPython finishes the
  statement first. If the statement writes in a transaction, the whole transaction is undone: `in_transaction` stays
  true, and writes and `commit()` raise `OperationalError` until `rollback()`.
- A connection that is closed by an adapter or by the iterator of `executemany()`
  raises `ProgrammingError` at once.
- `Connection.backup()` raises an error at once when its source has uncommitted changes, and after `timeout` when the
  other database is in WAL mode and another connection has it open. CPython tries again without an end.
- `sys.getsizeof` estimates shallow storage using a 64-bit Python layout. It cannot measure Lua heap use.
- On Linux, `pwd` reads local passwd records. Resource limits apply to child processes.
- `threading`, `asyncio` and `concurrent.futures` are provisional and will be redesigned.
  Threads cooperate on one OS thread. Sockets, pipes, `select` and waiting for a child let the other threads run.
  Opening a FIFO whose other end is not open yet stops them all, and so do looking up a host name and any blocking
  call for asyncio's tasks.
- What one `print` or `writelines` writes to a file, a pipe or a child stays in one piece when several threads write.
  Past 1 MiB it is written in pieces, and the text of a generator given to `writelines` line by line.
- A daemon thread's write to standard output or error that still waits for room when the program ends is finished. When
  an exception from a signal's handler ends the program, such as `KeyboardInterrupt` or `sys.exit` in the handler, the
  rest of such a write is dropped.
- A signal's handler can write to the file whose write it interrupted: its text comes after that write, and after the line
  end of a `print`. CPython raises `RuntimeError: reentrant call` for a long text or a binary file.
- `tarfile` and `shutil.unpack_archive` extract safely by default, a deliberate difference from Python 3.13.
  Without a filter they use the `data` filter and give no warning, as Python 3.14 does; 3.13 warns and trusts the
  archive. A member that would land outside the destination, a link that leads outside it or a device file raises a
  `tarfile.FilterError`, and stored owners are ignored. For an archive you trust, pass `filter="tar"` or
  `filter="fully_trusted"`, which act as in 3.13 and do not keep every hostile archive inside the destination.
- `tarfile` reads a whole archive that has a global header and no member, as `git archive` makes of an empty tree, as an
  empty one; CPython refuses it.
- `tarfile` raises `ReadError` for a header in the middle of an archive whose checksum is right but whose numbers are none.
  CPython takes it for the end of the archive, and the members after it are missing without a word.
- Python is refused under `--untrusted` and under `DSH_UNTRUSTED`.
- Under a policy (`DSH_POLICY`) every socket call is refused with `PermissionError`, so `http.client` and `urllib`
  cannot fetch `http:` URLs. `https:` requests go out as dialectsh script's do, with `net` events.
- Tracing is partial, finalization is not deterministic reference counting, and bytecode, frame and AST
  compiler APIs are incomplete. Float rounding and traceback locations can differ from CPython.

Performance depends on the workload. The table compares a development build with `python3.13`; both interpreters
printed the same output. The programs and their runner are not published yet.

On a shared Linux x86-64 VM with CPython 3.13.18, dialectsh took about
4.93 times as long as CPython across the 16 workloads (geometric mean,
excluding the startup control). Times are median milliseconds over nine
runs and include process startup.

| Workload | dialectsh | CPython | Ratio |
| --- | ---: | ---: | ---: |
| calls | 84.32 | 13.20 | 6.39× |
| keys | 85.86 | 13.60 | 6.32× |
| objects | 83.91 | 13.96 | 6.01× |
| generators | 78.43 | 14.17 | 5.54× |
| exceptions | 70.29 | 12.82 | 5.48× |
| regex | 94.16 | 17.66 | 5.33× |
| positional | 74.60 | 14.22 | 5.25× |
| attributes | 77.52 | 15.72 | 4.93× |
| strings | 77.71 | 16.02 | 4.85× |
| keywords | 75.65 | 15.70 | 4.82× |
| lines | 129.96 | 26.97 | 4.82× |
| containers | 80.23 | 16.68 | 4.81× |
| json_io | 93.45 | 19.95 | 4.68× |
| iteration | 63.40 | 16.66 | 3.81× |
| arithmetic | 91.45 | 25.57 | 3.58× |
| formatting | 63.15 | 17.99 | 3.51× |
| startup | 27.52 | 10.63 | 2.59× |

These are small end-to-end workloads, not general speed guarantees. Time your own programs on your machine for a
useful comparison.

## Pure-Python packages

Use trusted source directories on `PYTHONPATH` or add them to the mutable `sys.path`.
Wheels must be unpacked: importing directly from a wheel is not the package workflow.
Unpack trusted pure-Python wheels into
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
There is no bundled pip workflow.

## Report a difference from CPython

Open an [issue](https://github.com/dialectsh/dialectsh/issues) with a small standalone script,
the exact command, dialectsh version/build type, OS, CPython 3.13 version, and both runs' stdout,
stderr and exit status. Remove secrets and include any required package names and versions.
Say what you expected and whether the same script works on CPython 3.13.

The development checks are `t/python/run.sh`, `t/python/syntax.sh` and
`t/python/differential.py`; the differential runner compares with CPython 3.13.
