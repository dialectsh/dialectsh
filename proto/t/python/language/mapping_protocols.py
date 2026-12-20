# SPDX-License-Identifier: MIT
"""Observe mapping calls, dictionary storage and custom-key reuse."""


class Pairs:
    def keys(self):
        print("keys")
        yield "k"
        yield "x"
        print("done")

    def __getitem__(self, key):
        print("read", key)
        return key.upper()


def record(**kw):
    print(kw)


mapping = Pairs()
record(start=0, **mapping)
print({**mapping})
d = {}
d.update(mapping)
print(d)
try:
    record(k=1, **mapping)
except TypeError:
    print("duplicate")


class Default(dict):
    def __missing__(self, item):
        return NotImplemented

    def __setitem__(self, key, value):
        print("write", key)
        super().__setitem__(key, value)


a = Default(a=1)
print(a["x"] is NotImplemented, a.get("x"))
a["x"] = 2
b = Default.fromkeys("ab", False)
print(type(b) is Default, b, type(a.copy()) is dict)
print(type(a | {}) is dict, type({} | a) is dict)
other = a
a |= [("c", 3)]
print(a is other, a)
a["self"] = a
print(a)
del a["self"]


class Key:
    def __init__(self, number):
        self.number = number

    def __hash__(self):
        print("hash", self.number)
        return self.number


data = {Key(i): i for i in range(3)}
copy = dict(data)
print(data == copy, data.copy() == copy, {**data} == data)
print([k.number for k in reversed(data)])
print(list(reversed(data.values())))
it = reversed(data.items())
print(next(it)[1])
data.clear()
try:
    next(it)
except RuntimeError:
    print("changed")
