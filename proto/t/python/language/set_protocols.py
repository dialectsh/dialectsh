# SPDX-License-Identifier: MIT
"""Result types, key retention, callbacks and key/value views."""


class Bag(set):
    pass


class Frozen(frozenset):
    pass


for make in (set, frozenset, Bag, Frozen):
    a = make([1, 2, 2])
    b = {2, 3}
    for result in (a | b, a & b, a - b, a ^ b, a.copy()):
        print(type(result).__name__, sorted(result))
    print(sorted(a.union([3, 4], {5})), sorted(a.intersection([2, 1], {2})))
    print(a.issubset([1, 2, 3]), a.isdisjoint([4]), a.issuperset([1]))
    print(a == b, a == {1, 2}, a > {1}, {1} <= a)

a = {1, 2}
b = a
a |= {3}
a ^= {2, 5}
a -= {3}
a &= {5, 6}
print(a is b, sorted(b))
a.update([1, 2, 3])
a.difference_update([2, 5])
a.symmetric_difference_update([2, 3, 2])
a.intersection_update([1, 2])
print(sorted(a))
a.discard(123)
a -= a
print(a, bool(a))

f = frozenset([1, 2])
print(frozenset(f) is f, f.copy() is f, hash(f) == hash(frozenset([2, 1])))
print({1, 2} in {f}, {f: 4}[Frozen([2, 1])])
print({(f, 3.5): 42}[(Frozen([2, 1]), 3.5)])
for value in (set(), ([],), slice([]), {}.keys()):
    try:
        hash(value)
    except TypeError:
        print("unhashable")

d = {"a": 1, "b": 2}
e = {"a": 3, "b": 2}
print(sorted(d.items() ^ e.items()), sorted(d.keys() & ["a", "missing"]))
print(d.keys().isdisjoint("xyz"), d.items() >= {("b", 2)}, sorted({"z"} | d.keys()))
print({"a": []}.items() ^ {"a": []}.items())


class Key:
    def __init__(self, label):
        self.label = label

    def __eq__(self, other):
        print(self.label, "compared with", other.label)
        return True

    def __hash__(self):
        print("hash", self.label)
        return 0


left, right = Key("L"), Key("R")
a = {left: 1}
b = {right: 1}
print(a.items() ^ b.items())
