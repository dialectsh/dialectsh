# SPDX-License-Identifier: MIT
import sqlite3
c = sqlite3.connect(":memory:")
try: print(c.execute("select cast(x'ff' as text)").fetchone() is not None)
except Exception as e: print(type(e).__name__)
