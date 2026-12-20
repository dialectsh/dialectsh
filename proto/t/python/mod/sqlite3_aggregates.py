# SPDX-License-Identifier: MIT
import sqlite3
class Sum:
    def __init__(self):
        self.n = 0
    def step(self, x):
        self.n += x
    def finalize(self):
        return self.n
class Window(Sum):
    def inverse(self, x):
        self.n -= x
    def value(self):
        return self.n
class Broken:
    def step(self, x):
        raise ValueError(x)
    def finalize(self):
        return 1
class NoStep:
    def finalize(self):
        return 1
class NoFinal:
    def step(self, x):
        pass
class BadFinal(Sum):
    def finalize(self):
        raise ValueError
class BadInit(Sum):
    def __init__(self):
        raise ValueError
cx = sqlite3.connect(":memory:")
cx.execute("create table t(g, x)")
cx.executemany("insert into t values (?, ?)", [("a", 1), ("a", 2), ("b", 10), ("b", 20), ("b", 30)])
cx.create_aggregate("mysum", 1, Sum)
print(cx.execute("select g, mysum(x) from t group by g order by g").fetchall())
print(cx.execute("select mysum(x) from t where 0").fetchall())
cx.create_window_function("wsum", 1, Window)
print(cx.execute("select x, wsum(x) over (order by x rows between 1 preceding and current row) from t").fetchall())
for name, cls in [("broken", Broken), ("nostep", NoStep), ("nofinal", NoFinal), ("badfinal", BadFinal), ("badinit", BadInit)]:
    cx.create_aggregate(name, 1, cls)
    try:
        print(cx.execute(f"select {name}(x) from t").fetchall())
    except sqlite3.Error as e:
        print(name, type(e).__name__, e)
cx.create_window_function("nowin", 1, Sum)
try:
    cx.execute("select nowin(x) over (order by x rows between 1 preceding and current row) from t").fetchall()
except sqlite3.Error as e:
    print(type(e).__name__, e)
cx.create_window_function("wsum", 1, None)
try:
    cx.execute("select wsum(x) over () from t")
except sqlite3.OperationalError as e:
    print(e)
try:
    cx.create_window_function("w", 1)
except TypeError:
    print("TypeError")
