# SPDX-License-Identifier: MIT
import os
import tempfile

with tempfile.TemporaryDirectory() as directory:
    previous = os.getcwd()
    os.chdir(directory)
    try:
        import sqlite3, os
        try:
            sqlite3.Connection('db', 5, 0, '', True, sqlite3.Connection, 128, False, True).close()
        except Exception as e:
            print(type(e).__name__)
        print(os.path.exists('db'))
    finally:
        os.chdir(previous)
