# SPDX-License-Identifier: MIT
import sqlite3
c = sqlite3.connect(':memory:')
opt = sqlite3.SQLITE_DBCONFIG_ENABLE_FKEY
for flag in (0, 1):
    c.setconfig(opt, flag)
    print(c.getconfig(opt), c.execute('pragma foreign_keys').fetchone())
c.close()
