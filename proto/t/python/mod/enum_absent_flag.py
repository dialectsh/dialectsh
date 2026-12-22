# SPDX-License-Identifier: MIT
from enum import Flag
class State(Flag):
    READY = 1
    UNKNOWN = None
print(State(None), bool(State.UNKNOWN), list(State))
try:
    State.UNKNOWN | State.READY
except TypeError as exc:
    print(exc)
