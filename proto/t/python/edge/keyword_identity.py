# SPDX-License-Identifier: MIT
class Key(str):
    pass

key = Key("x")

def passthrough(**kwargs):
    return next(iter(kwargs)) is key

def receiver(x=1, **rest):
    return x, len(rest)

print(passthrough(**{key: 5}), receiver(**{key: 7}))
try:
    receiver(x=2, **{key: 3})
except TypeError:
    print("duplicate")

class Distinct(str):
    __hash__ = str.__hash__

    def __eq__(self, other):
        print("compare", other)
        return False

print(receiver(**{Distinct("x"): 9}))

class Alias(str):
    __hash__ = str.__hash__

    def __eq__(self, other):
        return other == "x"

print(receiver(**{Alias("unused"): 8}))
