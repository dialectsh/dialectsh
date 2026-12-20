# SPDX-License-Identifier: MIT
class Keys:
    one = 1
    same = True

    @property
    def key(self):
        print("read key")
        return "flag"


keys = Keys()


class Mapping(dict):
    def get(self, key, default):
        print("get", key, type(default).__name__)
        return super().get(key, default)

    def __missing__(self, key):
        raise AssertionError


for data in [Mapping(), Mapping(count=3), Mapping(flag=False, count=2)]:
    match data:
        case {keys.key: False, **rest}:
            print(rest, type(rest).__name__)
        case {**all_keys}:
            print(all_keys)

try:
    match {1: "a", 2: "b"}:
        case {Keys.one: x, Keys.same: y}:
            raise AssertionError
except ValueError:
    print("duplicate key")
match Keys.__dict__:
    case {"same": flag}:
        print("proxy", flag)


class Sequence(list):
    def __len__(self):
        print("len")
        return super().__len__()

    def __iter__(self):
        print("iter")
        return super().__iter__()

    def __getitem__(self, key):
        print("index", key)
        return super().__getitem__(key)


seq = Sequence([1, 2, 3])
match seq:
    case [_, _, _] if False:
        pass
    case [0, *_, end]:
        pass
    case [1, *_, end]:
        print(end)
match seq:
    case [1, *tail]:
        print(tail)
match seq:
    case list(subject):
        print(subject is seq)


class Point:
    __match_args__ = ("x", "y")
    x = 1

    @property
    def y(self):
        print("read y")
        return False

    @property
    def missing(self):
        raise AttributeError

    @property
    def broken(self):
        raise LookupError


class Child(Point):
    pass


p = Child()
match p:
    case Point(0, _):
        raise AssertionError
    case Point(missing=_):
        raise AssertionError
    case Child(1, y=y) as obj:
        print(obj is p, y)

try:
    match p:
        case Point(broken=_): pass
except LookupError:
    print("broken")

for args in (["x"], (3, "y"), ("x", "x"), ("x",)):
    Point.__match_args__ = args
    try:
        match p:
            case Point(a, b): pass
    except TypeError:
        print("bad args", args)

try:
    match p:
        case Point(a, x=b): pass
except TypeError:
    print("duplicate attribute")

try:
    match p:
        case keys(): pass
except TypeError:
    print("not a class")


class Number(int):
    pass


for value in [False, Number(3), 2.5, "abc", (1,), set(), {}, range(3)]:
    match value:
        case bool(x) | Number(x) | float(x) | str(x) | tuple(x) | set(x) | dict(x):
            print(type(x).__name__, x is value)
        case range(stop=n): print(n)


class Equal:
    def __eq__(self, other):
        print("compare", other)
        return [other]


match Equal():
    case True | None: raise AssertionError
    case keys.key: print("matched")
