# SPDX-License-Identifier: MIT
import sqlite3 as db
from collections.abc import Sequence

cx = db.connect(":memory:")
print(cx.IntegrityError is db.IntegrityError, issubclass(db.Row, Sequence))
print(db.SQLITE_SELECT, db.SQLITE_CONSTRAINT_UNIQUE, db.SQLITE_LIMIT_LENGTH)
cx.close()
