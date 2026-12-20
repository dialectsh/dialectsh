# SPDX-License-Identifier: MIT
import sqlite3, sys, posixpath
print(sqlite3.SQLITE_LIMIT_SQL_LENGTH, sys.flags.optimize, posixpath.normcase('Case'))
