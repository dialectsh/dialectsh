# SPDX-License-Identifier: MIT
import sqlite3
cx = sqlite3.connect(":memory:")
cx.create_function("twice", 1, lambda x: x * 2, deterministic=True)
cx.create_function("kinds", -1, lambda *a: ",".join(type(v).__name__ for v in a))
cx.create_function("echo", 1, lambda x: x)
print(cx.execute("select twice(21), twice(1.5), twice('ab')").fetchone())
print(cx.execute("select kinds(1, 2.5, 'x', x'00ff', null)").fetchone())
print(cx.execute("select echo(x'00ff'), typeof(echo(x'00ff')), echo(null), echo(true)").fetchone())
cx.create_function("ret", 1, lambda k: [None, True, 7, 0.25, "t", b"\x01", bytearray(b"ba")][k])
print([cx.execute("select ret(?), typeof(ret(?))", (k, k)).fetchone() for k in range(7)])
cx.create_function("fail", 0, lambda: 1 / 0)
cx.create_function("obj", 0, lambda: object())
cx.create_function("big", 0, lambda: 2 ** 70)
for q in ("select fail()", "select obj()", "select big()"):
    try:
        cx.execute(q).fetchall()
    except sqlite3.Error as e:
        print(type(e).__name__, e)
def ki():
    raise KeyboardInterrupt
cx.create_function("ki", 0, ki)
try:
    cx.execute("select ki()").fetchall()
except BaseException as e:
    print("ki", type(e).__name__)
cx.create_function("twice", 1, lambda x: x * 3)
print(cx.execute("select twice(2)").fetchone())
cx.create_function("twice", 1, None)
try:
    cx.execute("select twice(2)")
except sqlite3.OperationalError as e:
    print(e)
try:
    cx.create_function(1, 1, len)
except TypeError as e:
    print(e)
try:
    cx.create_function("x", "1", len)
except TypeError:
    print("TypeError")
try:
    cx.create_function("x", 1, len, True)
except TypeError:
    print("TypeError")
sqlite3.enable_callback_tracebacks(False)
cx.execute("create table t(a)")
cx.execute("insert into t values (1), (2), (3)")
print(cx.execute("select twice2 from (select a as twice2 from t) where echo(twice2) > 1").fetchall())
cx.close()
try:
    cx.create_function("x", 1, len)
except sqlite3.ProgrammingError as e:
    print(e)
import warnings
with warnings.catch_warnings(record=True) as caught:
    warnings.simplefilter("always")
    c2 = sqlite3.connect(":memory:")
    c2.create_function(name="f", narg=1, func=len)
    c2.create_aggregate("a", 1, aggregate_class=object)
    c2.set_authorizer(authorizer_callback=None)
    c2.set_progress_handler(progress_handler=None, n=1)
    c2.set_progress_handler(None, n=1)
    c2.close()
for w in caught:
    print(w.category.__name__, w.message)
