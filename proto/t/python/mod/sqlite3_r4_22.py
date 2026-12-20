# SPDX-License-Identifier: MIT
import sqlite3
c = sqlite3.connect(":memory:")
c.executescript("""create table t(x);
create trigger check_x before insert on t
begin select raise(abort,'bad x'); end;""")
try: c.execute("insert into t values (0)")
except Exception as e: print(type(e).__name__)
