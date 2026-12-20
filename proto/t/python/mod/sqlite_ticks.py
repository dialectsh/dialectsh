# SPDX-License-Identifier: MIT
import sqlite3, time
t = 1234567890.75
parts = time.localtime(t)
print(sqlite3.DateFromTicks(t) == sqlite3.Date(*parts[:3]))
print(sqlite3.TimeFromTicks(t) == sqlite3.Time(*parts[3:6]))
print(sqlite3.TimestampFromTicks(t) == sqlite3.Timestamp(*parts[:6]))
