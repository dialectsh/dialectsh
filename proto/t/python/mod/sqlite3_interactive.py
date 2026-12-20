# SPDX-License-Identifier: MIT
import io
import sys
import sqlite3
from sqlite3.__main__ import main
from contextlib import redirect_stdout, redirect_stderr

print(sqlite3.complete_statement("select ';'"), sqlite3.complete_statement("select 1; -- end"))
sys.stdin = io.StringIO("select\n3;\n.quit\n")
out = io.StringIO()
with redirect_stdout(out), redirect_stderr(io.StringIO()):
    try:
        main([])
    except SystemExit as exc:
        status = exc.code
print(status, repr(out.getvalue()))
