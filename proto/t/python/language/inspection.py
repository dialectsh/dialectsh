# SPDX-License-Identifier: MIT
import builtins

def inspect(value):
    other = value
    print(dir(), dir() == sorted(locals()))
    print(id(value) == id(other), id({}) != id(value))

inspect({"a": 42})
print(id(1) != id(1.0), id(False) != id(0), isinstance(id(None), int))
print(ascii(["kůň", "雪", "🐍"]), ascii("ascii"))
print("append" in dir([]), "update" in dir(dict), "dir" in dir(builtins))
class Base:
    inherited = 1

class Record(Base):
    own = 2

obj = Record()
obj.a = False
print([k for k in dir(obj) if not k.startswith("_")])
print([k for k in dir(Record) if not k.startswith("_")])
class Special:
    def __dir__(self):
        return ("z", "a", "z")
    def __repr__(self):
        return "žluťoučký"

print(dir(Special()), ascii(Special()))
class Meta(type):
    def __dir__(cls):
        return ["q", "r", "p"]

class C(metaclass=Meta):
    pass
print(dir(C))
