# SPDX-License-Identifier: MIT
for left in ({1}, set(), frozenset([1, 2])):
    for method in (left.intersection, left.issubset, left.issuperset, left.isdisjoint):
        it = iter([1, 2, 1, 3, 4])
        print(method(it), list(it))

def tail():
    yield 1
    raise AssertionError("consumed too much")

s = {1, 2}
try:
    s.intersection_update({1}, 42)
except TypeError:
    print(sorted(s))
try:
    print({1}.intersection(tail()))
except AssertionError:
    print("late error")

for method in ("discard", "remove"):
    s = {frozenset({1})}
    print({1} in s)
    try:
        getattr(s, method)({1})
        print(s)
        getattr(s, method)({1})
    except (TypeError, KeyError) as err:
        print(type(err).__name__, err.args)

class Key:
    def __init__(self):
        self.calls = 0

    def __hash__(self):
        self.calls += 1
        return 2

k = Key()
a = {k}
b = {k, 2}
print(k.calls, len(a & b), k.calls, len(a.intersection([k])), k.calls)
