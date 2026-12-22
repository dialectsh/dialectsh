# SPDX-License-Identifier: MIT
from collections import deque
from operator import length_hint


class Indexed:
    def __getitem__(self, i):
        return "abc"[i]


it = iter(Indexed())
print(it.__length_hint__(), length_hint(it, 99))
Indexed.__len__ = lambda self: 3
print(next(it), it.__length_hint__())
print(list(it), it.__length_hint__())


class Hinted:
    def __iter__(self):
        return self

    def __length_hint__(self):
        raise ValueError("hint")

    def __next__(self):
        raise StopIteration


for sep in ("", b""):
    try:
        sep.join(Hinted())
    except ValueError as exc:
        print(exc)

for make in (iter, reversed):
    data = deque("abc")
    it = make(data)
    print(next(it))
    data.rotate()
    print(length_hint(it))
    for _ in range(2):
        try:
            next(it)
        except Exception as exc:
            print(type(exc).__name__, length_hint(it))
for d in ({1: 2, 3: 4}, {1, 2}):
    it = iter(d)
    next(it)
    print(length_hint(it))
    d.clear()
    print(length_hint(it))
