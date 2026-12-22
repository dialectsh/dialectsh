# SPDX-License-Identifier: MIT
import sqlite3
class Decline:
    def __conform__(self, protocol):
        raise TypeError("no")
print(sqlite3.adapt(Decline(), sqlite3.PrepareProtocol, 17))
