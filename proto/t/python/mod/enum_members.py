# SPDX-License-Identifier: MIT
from enum import Enum, auto

class Empty(Enum):
    def _generate_next_value_(name, start, count, previous):
        return count + 5

class Rank(Empty):
    A = auto()
    B = auto()

print(bool(Empty), [m.value for m in reversed(Rank)])
for op in (lambda: setattr(Rank, 'A', 1), lambda: delattr(Rank, 'B')):
    try:
        op()
    except AttributeError:
        print('protected')
