# SPDX-License-Identifier: MIT
import sqlite3
src = sqlite3.connect(":memory:")
src.execute("create table t(a)")
src.executemany("insert into t values (?)", [(i,) for i in range(500)])
src.execute("create table pad(b)")
src.execute("insert into pad values (zeroblob(20000))")
src.commit()
dst = sqlite3.connect(":memory:")
steps = []
src.backup(dst, pages=2, progress=lambda status, remaining, total: steps.append((status, remaining, total)))
print(dst.execute("select count(*), sum(a) from t").fetchone())
print(len(steps) > 1, steps[-1][1], steps[0][2] == steps[-1][2])
dst2 = sqlite3.connect(":memory:")
src.backup(target=dst2)
print(dst2.execute("select count(*) from t").fetchone())
for bad in (lambda: src.backup(src), lambda: src.backup(1), lambda: src.backup(dst, progress=1)):
    try:
        bad()
    except (TypeError, ValueError) as e:
        print(type(e).__name__, e)
def stop(status, remaining, total):
    raise RuntimeError("stop")
try:
    src.backup(sqlite3.connect(":memory:"), pages=1, progress=stop)
except RuntimeError as e:
    print(e)
try:
    src.backup(sqlite3.connect(":memory:"), name="nosuch")
except sqlite3.OperationalError as e:
    print(e)
closed = sqlite3.connect(":memory:")
closed.close()
try:
    src.backup(closed)
except sqlite3.ProgrammingError as e:
    print(e)
