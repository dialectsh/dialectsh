# SPDX-License-Identifier: MIT
import operator

class Key:
    def __lt__(self, other):
        return NotImplemented

for op in (operator.lt, operator.le, operator.gt, operator.ge):
    try:
        op(Key(), 1)
    except TypeError as exc:
        print(exc)
