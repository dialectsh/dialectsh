# SPDX-License-Identifier: MIT
# Python 3.13 evaluates function annotations in the defining namespace.
events = []


def mark(value):
    events.append(value)
    return value


def inspect(label):
    def decorate(fn):
        print(label, events, fn.__annotations__)
        return fn

    return decorate


@inspect(mark("decorator"))
def build(
    a: mark("only") = mark(1), /, b: mark("regular") = mark(2),
    *rest: *(mark("star"),), flag: mark("keyword") = mark(3),
    **extras: mark("options")
) -> mark("result"):
    return a, b, rest, flag, extras


print(build(), build(9, 8, 7, answer=42))
print(events)
replacement = {"return": tuple}
build.__annotations__ = replacement
assert build.__annotations__ is replacement
try:
    build.__annotations__ = []
except TypeError:
    print("must be a dictionary")
build.__annotations__ = None
print(build.__annotations__)
build.__annotations__["item"] = int
del build.__annotations__
print(build.__annotations__)


def outer(kind):
    def inner(x: (seen := kind)) -> seen:
        return x

    return inner


left, right = outer(int), outer(str)
print(left.__annotations__, right.__annotations__)
assert left.__annotations__ is not right.__annotations__


class Record:
    kind = str
    __key: kind
    value: int = 3

    def read(self, __name: kind) -> value:
        return self.value


class Child(Record):
    pass


print(Record.__annotations__, Record().read.__annotations__)
assert Record.read.__annotations__ is Record().read.__annotations__
assert not hasattr(Record, "_Record__key")
namespace = Child.__dict__
print("__annotations__" in namespace, Child.__annotations__, namespace["__annotations__"])
assert Child.__annotations__ is not Record.__annotations__
