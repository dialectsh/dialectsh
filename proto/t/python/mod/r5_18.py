# SPDX-License-Identifier: MIT
import sqlite3
c = sqlite3.connect(':memory:')
sqlite3.register_converter('X', lambda b: 'value')
c = sqlite3.connect(':memory:', detect_types=sqlite3.PARSE_COLNAMES)
print(c.execute('select x\'\' as "a [X]"').fetchone())
print(c.execute('select \'\' as "a [X]"').fetchone())
print(c.execute("select x'', ''").fetchone())
