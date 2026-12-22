# SPDX-License-Identifier: MIT
try:
    compile("f(x=1, x=2)", "source/demo.py", "eval")
except SyntaxError as exc:
    print(str(exc), exc.filename, exc.lineno)
