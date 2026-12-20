# SPDX-License-Identifier: MIT
for run in (eval, exec):
    try:
        run("1" + chr(0xd800))
    except UnicodeEncodeError as exc:
        print(exc.start, exc.end, exc.reason)
for value in (0, []):
    try:
        eval("1", value)
    except TypeError as exc:
        print(exc)
