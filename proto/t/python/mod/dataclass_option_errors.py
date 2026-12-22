# SPDX-License-Identifier: MIT
from dataclasses import dataclass, make_dataclass
class Entry:
    def __gt__(self, other):
        return False
for operation in (lambda: dataclass(Entry, order=True),
                  lambda: dataclass(Entry, sort=False),
                  lambda: make_dataclass('D', [], sort=False)):
    try:
        operation()
    except TypeError as exc:
        print(exc)
