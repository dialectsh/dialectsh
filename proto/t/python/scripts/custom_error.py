# SPDX-License-Identifier: MIT
class InputError(ValueError):
    pass
try:
    raise InputError("invalid", 3)
except ValueError as exc:
    print(type(exc).__name__, str(exc))
