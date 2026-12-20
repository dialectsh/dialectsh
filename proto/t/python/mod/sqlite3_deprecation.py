# SPDX-License-Identifier: MIT
import sqlite3 as db
import warnings

with warnings.catch_warnings(record=True) as seen:
    warnings.simplefilter("always")
    c = db.connect(":memory:", 1, detect_types=db.PARSE_COLNAMES)
    c.set_trace_callback(trace_callback=None)
    print(c.execute('select :day as "d [date]"', (db.Date(2020, 1, 1),)).fetchone())
    print(c.execute("select ?1", (42,)).fetchone())
    print(c.execute("select :n", {"n": 2}).fetchone())
    c.close()
    print([w.category.__name__ for w in seen])
