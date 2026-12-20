# SPDX-License-Identifier: MIT
import sqlite3 as db

class Value:
    def __conform__(self, protocol):
        if protocol is db.PrepareProtocol:
            return 7

cx = db.connect(":memory:", detect_types=db.PARSE_COLNAMES)
print(db.adapt(Value()), db.adapt(Value(), None, 2))
db.register_adapter(Value, lambda x: 8)
db.register_converter("test", lambda b: int(b)+1)
print(cx.execute('select ? as "n [Test]"', (Value(),)).fetchone())
del db.adapters[Value, db.PrepareProtocol]
del db.converters["TEST"]
print(cx.execute('select ?', (Value(),)).fetchone())
cur = cx.cursor()
db.register_converter("loop", lambda b: cur.fetchone())
try:
    cur.execute('select 1 as "n [loop]"').fetchone()
except db.ProgrammingError:
    print("recursive")
cx.close()
