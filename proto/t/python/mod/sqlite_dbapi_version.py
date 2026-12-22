# SPDX-License-Identifier: MIT
import sqlite3, warnings
from sqlite3 import dbapi2
print(dbapi2.Connection is sqlite3.Connection)
with warnings.catch_warnings(record=True) as seen:
    warnings.simplefilter('always')
    print(dbapi2.version_info, sqlite3.version)
print([item.category.__name__ for item in seen])
