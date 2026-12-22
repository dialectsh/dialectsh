# SPDX-License-Identifier: MIT
import pickle


class Parent:
    __slots__ = ("value", "__hidden", "__dict__", "__weakref__")


class Child(Parent):
    __slots__ = "flag"


item = Child()
print(item.__getstate__(), Child.__slotnames__)
item._Parent__hidden = False
item.flag = 8
item.note = "abc"
print(item.__getstate__(), item.__getstate__()[0] is item.__dict__)
print(pickle.loads(pickle.dumps(item)).__getstate__())


class Custom:
    __slotnames__ = ["missing", "ready"]
    ready = True


print(Custom().__getstate__())
for names in ((1,), [1], None):
    Custom.__slotnames__ = names
    try:
        print(Custom().__getstate__())
    except TypeError as exc:
        print(exc)


class Mutating:
    __slotnames__ = ["property"]

    def __getattr__(self, attr):
        Mutating.__slotnames__.clear()
        raise AttributeError


try:
    Mutating().__getstate__()
except RuntimeError as exc:
    print(exc)


class Name(str):
    def __hash__(self):
        return 2


class Box:
    field = "default"


box = Box()
setattr(box, Name("field"), 3)
print(box.field, getattr(box, Name("field")))
delattr(box, Name("field"))
try:
    delattr(box, Name("field"))
except AttributeError:
    print("missing")


class Broken(str):
    def __hash__(self):
        raise ValueError


for obj in [object(), Box()]:
    try:
        print(getattr(obj, Broken("attr"), None))
    except ValueError:
        print("hash")


class InBody:
    __abstractmethods__ = {"method"}


print(type(InBody()).__name__)
Box.__abstractmethods__ = frozenset({"z", "a"})
try:
    Box()
except TypeError as exc:
    print(exc)


class Concrete(Box):
    pass


print(type(Concrete()).__name__)
del Box.__abstractmethods__
print(type(Box()).__name__)
