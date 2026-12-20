# SPDX-License-Identifier: MIT
"""Unbounded range indices, slice normalization, and bounded containers."""

x = 1 << 100


class Index:
    def __index__(self):
        return x


print(list(enumerate("abc", (1 << 63) - 1)), list(enumerate("xy", Index())))
r = range(x, -x, -3)
print(r, r[-1], r[1 << 80], r[::-1], r[:x:x])
print(bool(r), next(iter(r)), next(reversed(r)), r == range(x, -x, -3))
print(x in r, -x in r, r.count(x), r.count(x - 1), r.index(x - 3 * (1 << 80)))
print(list(range(x, x + 4)), list(range(-x, x, x)), sum(range(x, x + 4)))
for s in (slice(-x, x), slice(x, -x, -1), slice(x, 0, -x), slice(1, x, x)):
    print(s.indices(5), s.indices(x), "hello"[s], [1, 2, 3][s])
items = [1, 2, 3]
items[::x] = [9]
del items[::-x]
print(items, items.index(2, -x, x))
for action in (lambda: items[x], lambda: items.pop(x), lambda: len(r)):
    try:
        action()
    except (OverflowError, IndexError) as exc:
        print(type(exc).__name__)
