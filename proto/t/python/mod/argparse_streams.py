# SPDX-License-Identifier: MIT
import argparse, contextlib, io
p = argparse.ArgumentParser(prog='app')
s = io.StringIO()
with contextlib.redirect_stdout(None), contextlib.redirect_stderr(s):
    p.print_usage()
print(s.getvalue().strip())
with contextlib.redirect_stderr(None):
    try:
        p.exit(2, 'oops')
    except SystemExit as exc:
        print(exc.code)
