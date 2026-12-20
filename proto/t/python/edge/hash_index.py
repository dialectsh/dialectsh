# SPDX-License-Identifier: MIT
class Key:
    def __init__(self, value):
        self.value = value
        self.calls = 0

    def __hash__(self):
        self.calls += 1
        return 0

    def __eq__(self, other):
        return isinstance(other, Key) and self.value == other.value

a, b, c = Key("a"), Key("b"), Key("c")
d = {False: None, a: 1, b: 2, c: 3}
print(d[0], d[Key("a")], d.get(Key("b")), d[Key("c")])
copied = d.copy()
del d[Key("b")]
d[Key("c")] = 7
print(list(d.values()), list(copied.values()))
print(a.calls, b.calls, c.calls)
d.clear()
d[b] = "again"
print(d.pop(Key("b")), d)
s = {a, b, c}
s &= {b, c}
s.discard(Key("b"))
print(len(s), Key("c") in s, Key("a") in s)
s ^= {a, b}
print(sorted(x.value for x in s))

class Reentrant:
    def __hash__(self):
        return 5

    def __eq__(self, other):
        d.clear()
        d[5] = "fresh"
        return True

d = {Reentrant(): "stale"}
print(d[5])
