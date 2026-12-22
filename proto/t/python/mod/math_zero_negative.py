# SPDX-License-Identifier: MIT
for n in (0, 0.0, -0.0):
    try:
        print(n ** -1)
    except ZeroDivisionError as exc:
        print(exc)
