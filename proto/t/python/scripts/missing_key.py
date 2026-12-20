# SPDX-License-Identifier: MIT
try:
    {}["foo"]
except KeyError as exc:
    print(str(exc), repr(exc))
