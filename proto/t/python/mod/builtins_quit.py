# SPDX-License-Identifier: MIT
for stop in (exit, quit):
    try:
        stop(code="done")
    except SystemExit as exc:
        print(exc.code)
