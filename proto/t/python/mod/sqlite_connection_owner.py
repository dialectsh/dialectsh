# SPDX-License-Identifier: MIT
import sqlite3, threading
for flag in (1, 0):
    con = sqlite3.connect(':memory:', check_same_thread=flag)
    def read():
        try:
            print(con.execute('select 1').fetchone())
        except sqlite3.ProgrammingError:
            print('other thread')
    worker = threading.Thread(target=read)
    worker.start()
    worker.join()
    con.close()
