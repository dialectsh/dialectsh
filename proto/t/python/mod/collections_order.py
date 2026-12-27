# SPDX-License-Identifier: MIT
# The order of a dict's, an OrderedDict's and a set's keys through random deletions, insertions and moves, also as seen by
# a dict's iterators that were started before. Printed whole, so CPython is the reference; the numbers are the same in both.
from collections import OrderedDict
from zlib import crc32


class Numbers:
    def __init__(self, x):
        self.x = x

    def __call__(self, limit):
        self.x = (self.x * 1103515245 + 12345) % 2147483648
        return (self.x >> 8) % limit


class Key:
    """Keys whose hashes collide."""
    def __init__(self, v):
        self.v = v

    def __hash__(self):
        return self.v % 7

    def __eq__(self, other):
        return isinstance(other, Key) and self.v == other.v

    def __repr__(self):
        return "K%d" % self.v


def step(d, number, key, iterators, new):
    op = number(12)
    if op < 4:
        d[key] = new
    elif op < 7:
        return d.pop(key, None)
    elif op == 7:
        return d.popitem()
    elif op == 8 and type(d) is OrderedDict:
        if number(2):
            return d.popitem(last=False)
        d.move_to_end(key, last=bool(number(2)))
    elif op == 8 and key in d:
        # the size stays, so the iterators go on
        del d[key]
        d[new + 1000] = 1
    elif op == 9 and type(d) is dict:
        iterators.append(iter(d) if number(2) else iter(d.items()))
    elif op == 10 and iterators:
        return next(iterators[number(len(iterators))], "end")
    elif op == 11:
        return list(d) if number(2) else list(reversed(d))


def run(seed, kind):
    number = Numbers(seed)
    make = Key if number(4) == 0 else lambda i: i if i % 3 else str(i)
    d, size, iterators, seen = kind(), 5 + number(120), [], []
    for new in range(500):
        try:
            seen.append(step(d, number, make(number(size)), iterators, new))
        except (KeyError, RuntimeError) as e:
            seen.append(type(e).__name__ + str(e))
    return "%08x %s" % (crc32(repr(seen).encode()), list(d)[:12])


# (not 7: there an iterator loses its place because CPython rebuilds the table to a new size under it)
for seed in [*range(7), *range(8, 25)]:
    print(seed, run(seed, dict), run(seed, OrderedDict))

numbers = set(range(200))
for i in range(0, 200, 3):
    numbers.discard(i)
numbers |= {500, 501}
print(sorted(numbers), len(numbers), numbers == set(sorted(numbers)))
taken = [numbers.pop() for _ in range(100)]
print(len(set(taken)), len(numbers), numbers.isdisjoint(taken))

# an equal dict however it was made
d = OrderedDict((i, i) for i in range(40))
for i in range(10, 30):
    d.move_to_end(i, last=False)
print(list(d), d == dict(d), d == OrderedDict(sorted(d.items())))
d.move_to_end(29, last=False)
print(d.popitem(last=False), d.popitem(last=False), d.popitem())
try:
    d.move_to_end("none", last=False)
except KeyError as e:
    print("KeyError", e)
d.clear()
try:
    d.popitem(last=False)
except KeyError as e:
    print("KeyError", e)
