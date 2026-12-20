# SPDX-License-Identifier: MIT
try:
    int("12x")
except ValueError as exc:
    print(str(exc), exc.args)
