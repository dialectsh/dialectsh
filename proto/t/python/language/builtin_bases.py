# SPDX-License-Identifier: MIT
"""Native sequence storage and Python descriptors must agree on the receiver."""


class Rows(list):
    def __init__(self, source):
        super().__init__(source)
        self.calls = 0

    def append(self, value):
        self.calls += 1
        super().append(value * 10)

    def __len__(self):
        return 42


rows = Rows([1])
rows.append(2)
list.append(rows, 3)
print(isinstance(rows, list), type(rows) is Rows, rows.calls)
print(len(rows), list.__len__(rows), rows)
print(type(rows[:]) is list, rows[:])
print(list(reversed(rows)), list(rows))
print(type(rows + []) is list, type(rows.copy()) is list)
other = rows
rows += rows
rows *= 2
print(other is rows, list.__len__(rows), rows)
rows[0] = rows
print(rows)
rows.clear()


class Mixin:
    def append(self, value):
        super().append(value + 1)


class Derived(Mixin, Rows):
    pass


d = Derived([])
d.append(4)
print(d, d.calls, issubclass(Derived, list), Derived.__mro__[-2] is list)
Derived.__len__ = lambda self: 2
print(len(d))
del Derived.__len__
print(len(d))
try:
    list.append(1, 2)
except TypeError:
    print("wrong receiver")
try:
    class Conflict(tuple, list):
        pass
except TypeError:
    print("conflict")


class Receiver(list):
    def __getitem__(self, key):
        return key

    def __iter__(self):
        return iter([3, 5])


r = Receiver([4, 6])
print(r[1:3:0], r[2], list(r), list.__getitem__(r, 1))


class Letters(tuple):
    def __iter__(self):
        return iter(["A", "B"])


letters = Letters("xy")
print(letters, list(letters), "%s%s" % letters, letters == ("x", "y"))
print(("x", "a") < letters, type(letters * 1) is tuple, letters[:])
print(tuple(letters), letters + tuple(letters))


class Transformed(map):
    def __next__(self):
        return 10 * super().__next__()


m = Transformed(lambda n: n + 1, [1, 2, 3])
print(iter(m) is m, next(m), list(m))
