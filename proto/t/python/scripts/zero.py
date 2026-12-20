# SPDX-License-Identifier: MIT
try:
    print(1 / 0)
except ZeroDivisionError as exc:
    print(str(exc))
