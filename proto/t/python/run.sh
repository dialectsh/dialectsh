#!/bin/sh
# SPDX-License-Identifier: MIT
# Native frontend smoke checks. No CPython or external Lua is needed.
set -eu
export DSH_TEST_LUA=1  # Same-state isolation test on embedded builds
D=${1:-build/dialectsh}
P=$(CDPATH= cd -- "$(dirname "$0")" && pwd)
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
trap 'exit 1' HUP INT TERM

check() {
  name=$1 status=$2 out=$3 err=$4
  shift 4
  rc=0
  if [ "$name" = limit-dbm-killed ]; then
    # Keep sh's signal diagnostic on wait's stderr, separate from the interpreter's.
    "$D" "$@" >"$T/out" 2>"$T/err" &
    wait $! 2>/dev/null || rc=$?
  else
    "$D" "$@" >"$T/out" 2>"$T/err" || rc=$?
  fi
  if [ "$rc" = "$status" ] && [ "$(cat "$T/out")" = "$out" ] &&
      { if [ -z "$err" ]; then [ ! -s "$T/err" ]; else grep -Fq "$err" "$T/err"; fi; }; then
    echo "ok $name"
  else
    echo "BAD $name (status $rc)"
    cat "$T/out" "$T/err"
    : >"$T/bad" # (the suite goes on: all that fails on a system shows in one run)
  fi
}

(
  D=$(readlink -f "$D")
  mkdir "$T/review"
  cd "$T/review"
  printf 'abc\n' > original
  ln original original.bak
  printf "1\n2\n" > lines
  check native-aliases 0 "copy (self, /) copy ()
__copy__ (self, /) __copy__ ()
__copy__ (self, /) __copy__ ()
copy (self, /) copy ()
(self) ()
(self) ()
(self) ()
(self) ()" "" --dialect python "$P/smoke/native_aliases.py"
  check state-arguments 0 "True
1
2
True" "" --dialect python "$P/smoke/state_arguments.py"
  check inplace-invalid 0 "'original'" "" --dialect python "$P/smoke/r4_1.py"
  check inplace-link 0 "'ABC\n'" "" --dialect python "$P/smoke/r4_2.py"
  check timed-collision 0 "['one', 'two']" "" --dialect python "$P/smoke/r4_3.py"
  check config-close 0 True "" --dialect python "$P/smoke/r4_16.py"
  check emit-error 0 "'next\n'" "" --dialect python "$P/smoke/r4_17.py"
  check archive-arguments 0 "True
True" "" --dialect python "$P/smoke/archive_arguments.py"
  check tar-safe-default 0 "$(cat "$P/smoke/tar_safe_default.out")" "" --dialect python "$P/smoke/tar_safe_default.py"
  # not in mod/: CPython shares a database in WAL mode, dialectsh takes it for itself
  check sqlite-wal 0 "$(cat "$P/smoke/sqlite_wal.out")" "" --dialect python "$P/smoke/sqlite_wal.py"
  check sqlite-wal-own 0 "$(cat "$P/smoke/sqlite_wal_own.out")" "" --dialect python "$P/smoke/sqlite_wal_own.py"
  # not in mod/: CPython ignores a damaged stream after another one, and its data is lost
  check streams-damaged-later 0 "$(cat "$P/smoke/streams_damaged_later.out")" "" --dialect python "$P/smoke/streams_damaged_later.py"
  # not in mod/: CPython refuses a whole archive without members when it has a global header, as git archive writes one
  check tar-global-only 0 '[]' "" --dialect python -c 'import io, tarfile
out = io.BytesIO()
with tarfile.open(fileobj=out, mode="w", pax_headers={"comment": "0123"}):
    pass
print(tarfile.open(fileobj=io.BytesIO(out.getvalue())).getnames())'
  # not in mod/: CPython goes on with a closed connection, and takes a collation that fails for "equal"
  check sqlite-closed 0 "$(cat "$P/smoke/sqlite_closed.out")" "" --dialect python "$P/smoke/sqlite_closed.py"
  check sqlite-collation-error 0 "$(cat "$P/smoke/sqlite_collation_error.out")" "" --dialect python "$P/smoke/sqlite_collation_error.py"
  check sqlite-collation-returning 0 "$(cat "$P/smoke/sqlite_collation_returning.out")" "" --dialect python \
    "$P/smoke/sqlite_collation_returning.py"
)
# Under a policy: the modes of the open events, and every socket refused.
(
  D=$(readlink -f "$D")
  mkdir "$T/policy"
  cd "$T/policy"
  for name in f fr fw fa; do printf data > $name; done
  DSH_POLICY=$P/smoke/policy_open.lua; export DSH_POLICY
  check policy-open-modes 0 "$(cat "$P/smoke/policy_open.out")" "" --dialect python "$P/smoke/policy_open.py"
  check policy-sockets 0 "$(cat "$P/smoke/policy_net.out")" "" --dialect python "$P/smoke/policy_net.py"
  unset DSH_POLICY
  check policy-sockets-control 0 "$(sed 's/PermissionError 13$/ConnectionRefusedError 111/
    s/PermissionError \[.*/ConnectionRefusedError [Errno 111] Connection refused/; s/^bind .*/bind done/' "$P/smoke/policy_net.out")" "" \
    --dialect python "$P/smoke/policy_net.py"
)
# dbm.dumb replaces its index whole: other working directories, links, readers, and a kill at any moment.
(
  D=$(readlink -f "$D")
  mkdir "$T/dbm"
  cd "$T/dbm"
  check dbm-replace 0 "$(cat "$P/smoke/dbm_replace.out")" "" --dialect python "$P/smoke/dbm_replace.py" "$D"
  mkdir signals
  cd signals
  check dbm-signals 0 "$(cat "$P/smoke/dbm_signals.out")" "" --dialect python "$P/smoke/dbm_signals.py" "$D"
  cd ..
  mkdir shared
  cd shared
  ulimit -f 20000
  check dbm-shared 0 "$(cat "$P/smoke/dbm_shared.out")" "" --dialect python "$P/smoke/dbm_shared.py" "$D"
)
(
  D=$(readlink -f "$D")
  mkdir "$T/policy-dbm"
  cd "$T/policy-dbm"
  printf "'a', (0, 1)\n" > ro.dir
  printf 1 > ro.dat
  DSH_POLICY=$P/smoke/policy_dbm.lua; export DSH_POLICY
  check policy-dbm 0 "$(cat "$P/smoke/policy_dbm.out")" "" --dialect python "$P/smoke/policy_dbm.py"
)
# A file size limit: a file longer than it can still be cut, and what cannot be written loses nothing that was there.
# (Python ignores SIGXFSZ, so a write past the limit fails, as in CPython; the programs it starts do not)
(
  D=$(readlink -f "$D")
  mkdir "$T/limit"
  cd "$T/limit"
  head -c 1200000 /dev/zero > big
  ulimit -f 200
  check limit-truncate 0 "$(cat "$P/smoke/limit_truncate.out")" "" --dialect python "$P/smoke/limit_truncate.py"
  check limit-write 0 "$(cat "$P/smoke/limit_write.out")" "" --dialect python "$P/smoke/limit_write.py"
  check limit-dbm 0 "$(cat "$P/smoke/limit_dbm.out")" "" --dialect python "$P/smoke/limit_dbm.py"
  ulimit -c 0
  check limit-dbm-killed 153 True "" --dialect python "$P/smoke/limit_dbm_killed.py" write
  check limit-dbm-after 0 "{b'a': b'old'}" "" --dialect python "$P/smoke/limit_dbm_killed.py" read
  trap '' XFSZ
  check limit-dbm-ignored 0 "$(cat "$P/smoke/limit_dbm.out")" "" --dialect python "$P/smoke/limit_dbm.py"
)
# Run as a real script. The differential exec wrapper retains its globals.
check generator-shutdown 0 "$(cat "$P/smoke/generator_shutdown.out")" "" --dialect python "$P/smoke/generator_shutdown.py"
check native-import 0 True "" --dialect python "$P/edge/native_import.py"
# not in mod/: CPython now and then cuts a line in two
check threads-lines 0 "True
True" "" --dialect python "$P/smoke/threads_lines.py"
check print-lines 0 "$(cat "$P/smoke/print_lines.out")" "" --dialect python "$P/smoke/print_lines.py"
check exit-writes 0 "$(cat "$P/smoke/exit_writes.out")" "" --dialect python "$P/smoke/exit_writes.py"
# Prompts go to stderr. Keep their spaces when checking the exact sequence.
printf 'x = 40\ndef add(y):\n    return (x +\n            y)\n\nadd(2)\nNone\n"hi"\n' |
  check repl 0 "42
'hi'" '>>> ' --dialect python -i
[ "$(cat "$T/err")" = '>>> >>> ... ... ... >>> >>> >>> >>> ' ] || {
  echo "BAD repl prompts"
  cat "$T/err"
  exit 1
}
printf 'n = 9\n1/0\nx =\nn\nquit()\n99\n' |
  check repl-errors 0 9 'Traceback (most recent call last)' --dialect python -i
grep -q ZeroDivisionError "$T/err"
grep -q SyntaxError "$T/err"
printf '"""one\ntwo"""\n(5 +\n 6)\n' |
  check repl-literals 0 "'one\\ntwo'
11" '... ' --dialect python -i
printf '1+2\nprint(7)\n' | check piped-program 0 7 '' --dialect python
printf '1\n' | check repl-untrusted 2 '' 'cannot run untrusted' --untrusted --dialect python -i
(
  D=$(dirname "$(readlink -f "$D")")/dialectsh-python
  printf '6 * 7\nexit(3)\n99\n' | check own-repl 3 42 ">>> " -i
)
check repl-future 0 "'Unknown'" '... ' --dialect python -i <<'PYTHON'
from __future__ import annotations
@lambda fn: fn
def identity(value: Unknown):
    return value

identity.__annotations__["value"]
PYTHON
# One smoke file per native module, picked up by glob so parallel module work
# never edits this script: mod/<module>_<topic>.py prints exactly mod/<same>.out.
# The name must not be a module name, since the script directory is searched first.
extdir="$P/../../lib/rt/python/ext"
disabled=$(dirname "$(readlink -f "$D")")/no-pyext
for f in "$P"/mod/*.py; do
  base=${f##*/}
  if [ "${DSH_SKIP_SOCKETS:-0}" = 1 ]; then
    case $base in
      http_loopback.py|logging_handlers_net.py|signal_restart.py|socket_connect.py|socket_dgram.py|socket_listen.py|\
      socket_wake.py|socketserver_*.py|threads_http.py|threads_signals.py|threads_sockets.py|threads_timeouts.py)
        echo "skip mod-${base%.py}: sockets unavailable"; continue;;
    esac
  fi
  if [ -f "$disabled" ] && [ -f "$extdir/${base%%_*}.lua" ]; then continue; fi
  check "mod-$(basename "$f" .py)" 0 "$(cat "${f%.py}.out")" "" --dialect python "$f"
done
if [ -f "$disabled" ]; then
  check disabled-extension 1 "" ModuleNotFoundError --dialect python -c 'import psutil'
elif [ -f "$extdir/psutil.lua" ]; then
  mkdir -p "$T/ext/psutil"
  echo 'LINUX = "source"' >"$T/ext/psutil/__init__.py"
  (export PYTHONPATH="$T/ext"; check pure-package 0 source "" --dialect python -c 'import psutil; print(psutil.LINUX)')
  : >"$T/ext/psutil/_psutil_linux.so"
  (export PYTHONPATH="$T/ext"; check binary-package 0 True "" --dialect python -c 'import psutil; print(psutil.LINUX)')
fi
check importlib 0 "1 True 2 17
_pkg.state module _pkg.state not in sys.modules
the 'package' argument is required to perform a relative import for '.state'" "" --dialect python "$P/edge/importlib_api.py"
check source-import 0 "42 7 2
cannot import name 'absent' from '_pkg' (FILE)
No module named '_pkg.child.absent'; '_pkg.child' is not a package" "" --dialect python "$P/edge/source_import.py"
mkdir "$T/lib"
echo 'value = 19' >"$T/lib/helper.py"
echo 'import helper, sys; print(sys.path[:2], helper.value)' >"$T/search.py"
(export PYTHONPATH="$T/lib"; check pythonpath 0 "['$T', '$T/lib'] 19" "" --dialect python "$T/search.py")
(
  export HOME="$T/home" VIRTUAL_ENV="$T/env" PYTHONPATH="$T/lib:$T/lib"
  site=lib/python3.13/site-packages
  v="$VIRTUAL_ENV/$site"
  u="$HOME/.local/$site"
  mkdir -p "$v/a" "$v/b" "$u"
  printf '%s\n' '# ignored' 'import bad' missing a a >"$v/10.pth"
  printf '%s\n' "$v/b" >"$v/20.pth"
  echo 'value = 1' >"$v/helper.py"
  echo 'value = 2' >"$v/a/extra.py"
  echo 'value = 3' >"$v/b/extra.py"
  echo 'value = 4' >"$u/userlib.py"
  echo 'raise RuntimeError' >"$v/bad.py"
  touch "$v/speedups.so"
  cat >"$T/sitecheck.py" <<'PY'
import sys, helper, extra, userlib
try:
    import speedups
except ModuleNotFoundError:
    print(sys.path, helper.value, extra.value, userlib.value)
PY
  check sites 0 "['$T', '$T/lib', '$v', '$v/a', '$v/b', '$u'] 19 2 4" "" --dialect python "$T/sitecheck.py"
  mkdir -p "$T/extra/c"
  printf '%s\n' c "$v/a" >"$T/extra/x.pth"
  check site-module 0 "True True True
['$T/extra', '$T/extra/c']" "" --dialect python -c "import site, sys
print(site.ENABLE_USER_SITE, site.getsitepackages() == ['$v'], site.USER_SITE == '$u')
n = len(sys.path); site.addsitedir('$T/extra'); site.addsitedir('$T/extra'); print(sys.path[n:])"
)
# __file__ and the other names of the program's file, by every kind of path, compared with CPython 3.13's answers
if sh "$P/smoke/main_file.sh" "$(dirname "$(readlink -f "$D")")/dialectsh-python" >"$T/out" 2>"$T/err" &&
    diff "$P/smoke/main_file.out" "$T/out" >"$T/diff"; then
  echo "ok main-file"
else
  echo "BAD main-file"
  cat "$T/err" "$T/diff"
  : >"$T/bad"
fi
# -h is --help before -c, alone or with it; the rest of the word -c is in is the program, and so is no option after it
py=$(dirname "$(readlink -f "$D")")/dialectsh-python
"$py" --help >"$T/help"
if [ -s "$T/help" ] && echo 'print(1)' | "$py" -h | cmp - "$T/help" && "$py" -hc 'print(1)' | cmp - "$T/help" &&
    echo 'print(1)' | "$py" -u -h | cmp - "$T/help" &&
    [ "$("$py" '-ucimport sys; print(sys.argv)' -h)" = "['-c', '-h']" ] &&
    [ "$("$py" -c 'import sys; print(sys.argv)' -h)" = "['-c', '-h']" ]; then
  echo "ok help-letter"
else
  echo "BAD help-letter"
  : >"$T/bad"
fi
check command-path 0 "''" "" --dialect python -c 'import sys; print(repr(sys.path[0]))'
echo 'value = 1' >"$T/editable.py"
cat >"$T/change.py" <<'PY'
import editable, importlib, sys
with open(editable.__file__, 'w') as f:
    f.write('value = 23\n')
print(editable.value, importlib.reload(editable).value)
with open(editable.__file__, 'w') as f:
    f.write('if :\n')
try:
    importlib.reload(editable)
except SyntaxError as e:
    print(e.filename == editable.__file__, sys.modules['editable'] is editable)
PY
check reload-edited 0 "1 23
True True" "" --dialect python "$T/change.py"
echo 'import cwd_only' >"$T/isolated.py"
echo 'raise AssertionError' >"$T/lib/cwd_only.py"
(
  unset PYTHONPATH
  D=$(realpath "$D")
  cd "$T/lib"
  check script-search 1 "" "No module named 'cwd_only'" --dialect python "$T/isolated.py"
)
check stdin-path 0 "''" "" --dialect python <<'PY'
import sys
print(repr(sys.path[0]))
PY
check command 0 '42' '' --dialect=python -c 'print(6 * 7)'
check sys-args 0 "['-c', 'a', 'b'] dialectsh" '' --dialect python -c 'import sys
print(sys.argv, sys.implementation.name)' a b
echo 'import sys; print(sys.argv[0] == __file__, *sys.argv[1:])' >"$T/script.py"
check sys-script 0 'True a b' '' --dialect python "$T/script.py" a b
printf 'abc\r\ndef\n' >"$T/input"
check sys-streams 7 "a bc ['def\\n']" 'oops' --dialect python -c 'import sys
print(sys.stdin.read(1),sys.stdin.readline().strip(),list(sys.stdin))
print("oops",file=sys.stderr,flush=True)
sys.exit(7)' <"$T/input"
check sys-reason 1 '' 'reason' --dialect python -c 'import sys; sys.exit("reason")'
check sys-none 0 '' '' --dialect python -c 'import sys; sys.exit()'
check sys-negative 255 '' '' --dialect python -c 'import sys; sys.exit(-1)'
check sys-wrap 1 '' '' --dialect python -c 'import sys; sys.exit(257)'
check io-trace 1 text 'Traceback (most recent call last)' --dialect python "$P/edge/io_trace.py"
check sys-redirect 1 '' '' --dialect python -c 'import sys
sys.stderr = open(sys.argv[1],"w")
raise RuntimeError("redirected")' "$T/trace"
grep -Fq 'RuntimeError: redirected' "$T/trace"
check input 0 'name? abc def' '' --dialect python -c 'print(input("name? "),input())' <"$T/input"
check input-eof 0 'ready? done' '' --dialect python "$P/edge/input_eof.py" </dev/null
check disk 0 "7 0 'é\r' 3
17 True
8
['é\n', 'a\n', '�']
strict
b'\xc3\xa9' 4 2
b'\xc3\xa9ok'" '' --dialect python "$P/boundaries/io_disk.py" "$T/data"
check memory 0 "['one\\n', 'two'] b'abc'" '' --dialect python -c 'from io import StringIO, BytesIO
print(list(StringIO("one\ntwo")), BytesIO(b"abc").read())'
check main-attrs 0 'True True None None' '' --dialect python -c 'print("__doc__" in globals(), "__package__" in globals(), __doc__, __package__)'
check exception-notes 1 '' 'extra detail' --dialect python -c 'e = ValueError("failure")
e.add_note("extra detail")
raise e'
check exit-seven 7 'cleanup' '' --dialect python -c 'try:
    raise SystemExit(7)
finally:
    print("cleanup")'
check exit-reason 1 '' 'reason' --dialect python -c 'raise SystemExit("reason")'
check exit-property 6 '' '' --dialect python -c 'class Exit(SystemExit):
    @property
    def code(self):
        return 6
raise Exit(4)'
check exit-bad-property 1 '' '4' --dialect python -c 'class Exit(SystemExit):
    @property
    def code(self):
        raise ValueError()
raise Exit(4)'
check exit-none 0 '' '' --dialect python -c 'raise SystemExit()'
check exit-updated 3 '' '' --dialect python -c 'e = SystemExit(1)
e.code = 3
raise e'
check exception-chain 1 '' 'The above exception was the direct cause' --dialect python -c 'try:
    raise KeyError("key")
except KeyError as exc:
    raise ValueError("value") from exc'
check bigint 0 '18446744073709551616' '' --dialect python "$P/language/bigint.py"
check wide-division 0 '(-340282366920938463463374607431768211456, 29)' '' --dialect python \
  -c 'print(divmod(29 - (31 << 128), 31))'
check wide-guard 0 'bounded' '' --dialect python -c 'try:
    1 << (1 << 20)
except OverflowError:
    print("bounded")'
check stdin 0 'č 3' '' --dialect python <<'PY'
print("č", sum(i for i in range(3)))
PY
check unicode 0 'ος Ss ǅ True False' '' --dialect python <<'PY'
print("ΟΣ".lower(), "ß".title(), "ǆ".capitalize(), "²".isdigit(), "²".isdecimal())
PY
check binary 0 'č 00ffc48d [255, 0]' '' --dialect python <<'PY'
data = bytearray(b'\0\xff' + 'č'.encode())
saved = bytes(data)
data[::2] = b'\xff\x00'
print(saved[2:].decode(), saved.hex(), list(data[::2]))
PY
check mixed-literals 1 '' 'cannot mix bytes' --dialect python -c 'print("unreachable"); b"x" "y"'
check nonascii-bytes 1 '' 'ASCII literal' --dialect python -c 'b"č"'
check truncated-byte 1 '' 'truncated' --dialect python -c 'b"\x1"'
check duplicate-byte-key 1 '' 'duplicate key' --dialect python -c 'match obj:
    case {b"x": a, b"\x78": b}: pass'
check memoryview 0 '42 343221' '' --dialect python <<'PY'
data = bytearray(b'40')
with memoryview(data) as view:
    view[-1] = 50
    try:
        data.append(33)
    except BufferError:
        number = int(view)
data.append(33)
print(number, data.hex())
PY
check pipeline 0 'begin 3
stream closed
end
{2: 3, 3: 6}
begin 3
stream closed
rejected -1
{4: 9}' '' --dialect python "$P/language/pipeline.py"
check check 0 '' '' --dialect python --check "$P/language/pipeline.py" "$P/edge/uncaught_frames.py"
printf 'print("must not run")\nreturn 1\n' >"$T/invalid.py"
check compile 1 "$T/invalid.py:2:1: return outside function" '' --dialect python --check "$T/invalid.py"
check syntax 1 '' "'return' outside function" --dialect python "$T/invalid.py"
check before-global 1 '' 'used before global declaration' --dialect python -c 'x = 1; global x'
check annotated-global 1 '' "annotated name 'x' can't be global" --dialect python -c 'global x; x: int; global x'
check annotated-nonlocal 1 '' "annotated name 'x' can't be nonlocal" --dialect python -c 'def outer():
    x = 1
    def inner(): nonlocal x; x: int'
check annotated-tuple 1 '' 'invalid assignment target' --dialect python -c 'a, b: int = 1, 2'
check future-annotations 0 'Missing list[T] tuple[T, ...]' '' --dialect python <<'PY'
from __future__ import annotations
item: Missing
def f(x: list[T]) -> tuple[T, ...]:
    pass
print(__annotations__["item"], f.__annotations__["x"], f.__annotations__["return"])
PY
check future-placement 1 '' 'beginning of the file' --dialect python -c 'print("unreachable")
from __future__ import annotations'
check future-nested 1 '' 'beginning of the file' --dialect python -c 'def f():
    from __future__ import annotations'
check future-feature 1 '' 'future feature invalid is not defined' --dialect python -c 'from __future__ import invalid'
check future-binding 1 '' 'named expression cannot' --dialect python -c 'from __future__ import annotations
value: (captured := int)'
check annotations 0 'True True
True None' '' --dialect python -c 'def f(x: list[int]) -> str | None:
    yield from x
print(f.__annotations__["x"] == list[int], isinstance(None, f.__annotations__["return"]))
g = f([])
print(g.gi_code is f.__code__, g.gi_yieldfrom)'
check nonlocal 1 '' 'no binding for nonlocal' --dialect python -c 'def missing(): nonlocal x'
check rebind 1 '' 'rebinds comprehension variable' --dialect python -c '[[i := j for j in [1]] for i in [2]]'
check class-walrus 1 '' 'within class body' --dialect python -c 'class A: xs = [(a := i) for i in [0]]'
check iterable-walrus 1 '' 'comprehension iterable' --dialect python -c '[i for i in (it := [1])]'
check indentation 1 '' 'IndentationError' --dialect python -c 'if True:
print("unreachable")'
check match 0 '3 [4] 5' '' --dialect python <<'PY'
match {"a": [3, 4], "b": 5}:
    case {"a": [int(x), *tail], **rest} if x:
        print(x, tail, rest["b"])
PY
check match-duplicate 1 '' 'multiple assignments' --dialect python -c 'print("unreachable")
match obj:
    case [x, {"a": x}]: pass'
check match-wide 1 '' 'mapping pattern checks duplicate key' --dialect python -c 'print("unreachable")
match {}:
    case {9223372036854775808: a, 0x8000000000000000: b}: pass'
check match-wide-float 1 '' 'mapping pattern checks duplicate key' --dialect python -c 'match {}:
    case {-9223372036854775808: a, -9223372036854775808.0: b}: pass'
check match-unreachable 1 '' 'makes remaining patterns unreachable' --dialect python -c 'match obj:
    case 0 | _: pass
    case 1: pass'
check match-bindings 1 '' 'alternative patterns bind different names' --dialect python -c 'match obj:
    case [x] | [y]: pass'
check match-star 1 '' 'multiple starred names' --dialect python -c 'match obj:
    case [*x, *_]: pass'
check match-key 1 '' 'duplicate key' --dialect python -c 'match obj:
    case {1: a, True: b}: pass'
check match-attr 1 '' 'attribute name repeated' --dialect python -c 'match obj:
    case Point(x=a, x=b): pass'
check match-rest 1 '' 'as a target' --dialect python -c 'match obj:
    case {**_}: pass'
check match-global 1 '' 'used before global declaration' --dialect python -c 'def f(obj):
    match obj:
        case [x]: pass
    global x'
check bases-empty 0 'TypeError
True ['"'"'C'"'"', '"'"'B'"'"', '"'"'A'"'"', '"'"'object'"'"']' '' --dialect python "$P/edge/bases_empty.py"
check script-spec 0 'None True' '' --dialect python -c 'print(__spec__, "__spec__" in globals())'
check trace 1 'cleanup' 'line 5, in fail' --dialect python "$P/edge/uncaught_frames.py"
check untrusted 2 '' 'cannot run untrusted' --untrusted --dialect python -c 'print(1)'
check untrusted3-removed 2 '' 'was removed after 0.1.1' --untrusted=3 --dialect python -c 'print(1)'
check untrusted2 2 '' 'cannot run untrusted' --untrusted=2 --dialect python -c 'print(1)'
(export DSH_UNTRUSTED=1; check untrusted-env 2 '' 'cannot run untrusted' --dialect python -c 'print(1)')
check untrusted-file 2 '' 'cannot run untrusted' --untrusted --dialect python "$P/language/bigint.py"
# the frontend's own name, beside the real binary (a development build makes it)
V=$("$D" --dialect lua -c 'io.write(R.VERSION)')
D0=$D D=$(dirname "$(readlink -f "$D0")")/dialectsh-python
check own-name 0 '42' '' -c 'print(6 * 7)'
check own-name-untrusted 2 '' 'cannot run untrusted' --untrusted -c 'print(1)'
check version 0 "dialectsh $V (Python 3.13 subset, experimental)" '' --version
D=$D0
# A fault inside a native function is a SystemError; limits, refusals and cancellation stay out of Python's reach.
check lua-faults 0 "$(cat "$P/smoke/lua_faults.out")" "" --dialect lua "$P/smoke/lua_faults.lua"
check sqlite-cursor-gc 0 "$(cat "$P/smoke/sqlite_cursor_gc.out")" "" --dialect lua "$P/smoke/sqlite_cursor_gc.lua"
check internal-errors 0 "$(cat "$P/smoke/internal_errors.out")" "denied by policy: secret" \
  --dialect lua "$P/smoke/internal_errors.lua"
# Separate compiler invocations on the same VM must not share interpreter state.
check isolation 0 '1
1' '' --dialect lua -c '
local S = R.cur
for i = 1, 2 do
  R.eval(S, [[
try:
    count += 1
except NameError:
    count = 1
print(count)
]], "python", "test.py")
end'
check complex-invalid 1 '' 'imaginary number required' --dialect python -c 'match 1:
    case 1+2: pass'
check complex-order 1 '' 'real number required' --dialect python -c 'match 1:
    case 1j+2j: pass'
check complex-duplicate 1 '' 'mapping pattern checks duplicate key' --dialect python -c 'print("unreachable")
match {}:
    case {1j: a, 0+1j: b}: pass'
check complex-wide 1 '' 'mapping pattern checks duplicate key' --dialect python -c 'match {}:
    case {0x40000000000000001+0j: a, 73786976294838206464: b}: pass'
check complex-bool 1 '' 'mapping pattern checks duplicate key' --dialect python -c 'match {}:
    case {1-0j: a, True: b}: pass'
check invalid-identifier 1 '' 'invalid identifier character U+2744' --dialect python -c 'print("unreachable")
ice❄ = 1'
check invalid-start 1 '' 'invalid identifier character U+0301' --dialect python -c '́mark = 1'
check normalized-parameter 1 '' 'duplicate' --dialect python -c 'def f(K, K): pass'
check normalized-keyword 1 '' 'repeated' --dialect python -c 'f(μ=1, µ=2)'
check bad-unicode-name 1 '' 'unknown or unsupported Unicode character name' --dialect python -c 'print("unreachable")
print("\N{NO SUCH LETTER}")'
check bad-unicode-range 1 '' 'unknown or unsupported Unicode character name' --dialect python -c 'print("\N{CJK UNIFIED IDEOGRAPH-FFFF}")'
check bad-unicode-brace 1 '' 'malformed named Unicode escape' --dialect python -c 'print("\N{LEFT CURLY BRACKET")'
check duplicate-type-param 1 '' 'duplicate type parameter' --dialect python -c 'type Broken[T, T] = T'
check default-type-param 1 '' 'non-default type parameter' --dialect python -c 'class Broken[T=int, U]: pass'
check walrus-type-alias 1 '' 'invalid expression' --dialect python -c 'type Invalid = (name := int)'
check nonlocal-type-param 1 '' 'nonlocal binding not allowed' --dialect python -c 'def f[T]():
    nonlocal T'
check class-base-walrus 1 '' 'invalid expression' --dialect python -c 'class A[T]((x := list[T])): pass'
check param-walrus 1 '' 'invalid expression' --dialect python -c 'def f[T](a: (x := T)): pass'
check no-diamond 1 '' 'invalid syntax' --dialect python -c 'x = 1 <> 2'
check barry-comparison 1 '' 'with Barry' --dialect python -c 'from __future__ import barry_as_FLUFL
x = 1 != 2'
check eval 0 '42 11' '' --dialect python <<'PY'
env = {"n": 7}
op = compile("n * 6", "example", "eval")
exec("def add(x): return x + n", env)
print(eval(op, env), env["add"](4))
PY
check import-only 0 '3
absent' '' --dialect python <<'PY'
from builtins import len as size
print(size("abc"))
try:
    import absent
except ModuleNotFoundError as err:
    print(err.name)
PY
check no-star-in-function 1 '' 'import * only allowed at module level' --dialect python -c 'def local():
    from nope import *'
check except-star 0 '1 1' '' --dialect python -c 'try:
    raise ExceptionGroup("two", [ValueError(), KeyError()])
except* ValueError as v:
    n = len(v.exceptions)
except* LookupError as k:
    print(n, len(k.exceptions))'
check except-star-mixed 1 '' 'cannot have both' --dialect python -c 'try: pass
except* ValueError: pass
except TypeError: pass'
check except-star-bare 1 '' 'expected one or more exception types' --dialect python -c 'try: pass
except*: pass'
check except-star-return 1 '' 'return cannot exit' --dialect python -c 'def f():
    try: pass
    except* ValueError: return'
check except-star-break 1 '' 'break cannot exit' --dialect python -c 'while True:
    try: pass
    except* ValueError: break'
check except-star-continue 1 '' 'continue cannot exit' --dialect python -c 'for i in items:
    try: pass
    except* ValueError:
        try: pass
        finally: continue'
check async 0 '42' '' --dialect python -c 'async def items():
    yield 40
async def add():
    return sum([x + 2 async for x in items()])
try: add().send(None)
except StopIteration as result: print(result.value)'
check await-scope 1 '' 'outside async function' --dialect python -c 'print("unreachable")
await f()'
check async-for-scope 1 '' 'outside async function' --dialect python -c 'def f():
    async for x in xs: pass'
check async-with-scope 1 '' 'outside async function' --dialect python -c 'async with cm: pass'
check async-nested-scope 1 '' 'outside async function' --dialect python -c 'async def outer():
    def inner(): return await f()'
check async-comp-scope 1 '' 'outside async function' --dialect python -c '[x async for x in xs]'
check async-yield-from 1 '' 'inside async function' --dialect python -c 'async def f(): yield from xs'
check async-return 1 '' 'return with value in async generator' --dialect python -c 'async def f():
    return 0
    yield'
# Bound trees before recursive passes. CPython also raises RecursionError on this long chain.
check deep-chain 0 'RecursionError ok' '' --dialect python -c 'try: compile("1" + "+1" * 20000, "s", "eval")
except RecursionError: print("RecursionError", eval("1" + "+1" * 2000) == 2001 and "ok")'
check deep-unary 0 'MemoryError' '' --dialect python -c 'try: compile("-" * 100000 + "1", "s", "eval")
except MemoryError: print("MemoryError")'
check deep-lambdas 0 'SyntaxError 1' '' --dialect python -c 'try: compile("lambda:" * 1001 + "1", "s", "eval")
except SyntaxError: print("SyntaxError", eval("lambda:" * 50 + "1") is not None and 1)'
# Lua's own stack limits (a deep repr, generators nested by yield from) reach Python handlers as RecursionError.
check lua-stack-limit 0 'RecursionError RecursionError' '' --dialect python -c 'x = []
for i in range(100000): x = [x]
try: str(x)
except RecursionError: print("RecursionError", end=" ")
def gen(n): yield from gen(n + 1)
try: next(gen(0))
except RecursionError: print("RecursionError")'
check star-call 0 '(1, 2)
(0, 1, 2)' '' --dialect python "$P/edge/star_call.py"
check field-conversion 0 '[1]' '' --dialect python "$P/edge/field_conversion.py"
check exit-truth 0 'ValueError' '' --dialect python "$P/edge/exit_truth.py"
check infinite-power 0 'inf
inf
-0.0
-inf
1.0' '' --dialect python "$P/edge/infinite_power.py"
check set-name-note 0 'ValueError NoneType
["Error calling __set_name__ on '"'"'D'"'"' instance '"'"'x'"'"' in '"'"'C'"'"'"]' '' --dialect python "$P/edge/set_name_note.py"
check next-lookup 0 '1
1
2
2
get
1' '' --dialect python "$P/edge/next_lookup.py"
check star-hooks 0 'iter
iter
hint
[]
iter
iter
tail
iter
spread' '' --dialect python "$P/edge/star_hooks.py"
check reflected-repeat 0 'wow wow wow custom
[1, 1, 1] [1, 1]' '' --dialect python "$P/edge/reflected_repeat.py"
# A checker that accepts every input must fail the standalone matrix.
status=0
sh "$P/syntax.sh" /bin/true >"$T/matrix" || status=$?
if [ "$status" != 1 ] || ! grep -q '^BAD ' "$T/matrix"; then
  echo "BAD syntax mismatch status $status"
  exit 1
fi
echo "ok syntax mismatch status"

# -m: the native modules with a command, a refusal in words for the others, and the user's own modules and packages
check module-sqlite 0 'usage: python -m sqlite3 [-h] [-v] [database] [sql]' '' --dialect python -m sqlite3 -h
check module-sqlite-query 0 '(2, 3)' '' --dialect python -m sqlite3 :memory: 'select 1+1, 3'
check module-calendar 0 '   February 2021
Mo Tu We Th Fr Sa Su
 1  2  3  4  5  6  7
 8  9 10 11 12 13 14
15 16 17 18 19 20 21
22 23 24 25 26 27 28' '' --dialect python -m calendar 2021 2
check module-uuid 0 4f3f2898-69e3-5a0d-820a-c4e87987dbce '' --dialect python -m uuid -u uuid5 -n @dns -N a
for m in random http.server asyncio http xml.etree.ElementTree; do
  check "module-refused-$m" 1 '' "dialectsh-python: -m $m is not supported; CPython has it, dialectsh-python does not; " --dialect python -m $m
done
check module-missing 1 '' 'dialectsh-python: No module named nosuch' --dialect python -m nosuch
(
  mkdir -p "$T/mods/tool" "$T/mods/bare"
  : >"$T/mods/tool/__init__.py"
  : >"$T/mods/bare/__init__.py"
  echo 'import sys; print(__name__, __package__, sys.argv[1:])' >"$T/mods/tool/__main__.py"
  export PYTHONPATH="$T/mods"
  check module-package 0 "__main__ tool ['x', '-h']" '' --dialect python -m tool x -h
  check module-bare 1 '' "No module named bare.__main__; 'bare' is a package and cannot be directly executed" \
    --dialect python -m bare
)

check positional-binding 0 'old False
new 2
shadow 3
property 4' '' --dialect python -c '
class Base:
    def f(self, x):
        print("old", x)
class Child(Base):
    pass
obj = Child()
def change():
    Base.f = lambda self, x: print("new", x)
    return False
obj.f(change())
obj.f(2)
obj.f = lambda x: print("shadow", x)
obj.f(3)
Base.f = property(lambda self: lambda x: print("property", x))
obj.f(4)'

check direct-loop 0 '1
2
9223372036854775806
-9223372036854775807
9223372036854775808' '' --dialect python -c '
items = [1]
for x in items:
    print(x)
    if x == 1:
        items.append(2)
for x in range(2**63 - 2, 2**63 - 1, 3):
    print(x)
for x in range(-2**63 + 1, -2**63, -3):
    print(x)
for x in range(2**63, 2**63 + 1):
    print(x)'
[ ! -e "$T/bad" ]
