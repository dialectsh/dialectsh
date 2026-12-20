# SPDX-License-Identifier: MIT
"""Warm up direct dispatch, then change the assumptions behind it."""


def plain(x):
    return False


def stream(*items):
    return items


def pair(x, y=4):
    return x + y


original = plain.__code__
print(plain(1))
plain.__code__ = stream.__code__
print(list(plain(2)))
plain.__code__ = pair.__code__
plain.__defaults__ = (5,)
print(plain(3), plain(3, 6))
plain.__code__ = original
print(plain(1))


class Parent:
    def __init__(self, x):
        self.x = x


class Child(Parent):
    pass


def changed(self, x):
    self.x = x + 1


print(Child(7).x)
Parent.__init__ = changed
print(Child(7).x)
Parent.__new__ = staticmethod(lambda cls, x: x * 2)
print(Child(7))


class Custom(ValueError):
    def __init__(self, x):
        super().__init__(x + 1)


for exc in (ValueError(2), Custom(2), SystemExit(2), StopIteration(2)):
    print(exc.args)


env = {"a": False, "__builtins__": {"b": 3}}
exec("""
v = a, b
__builtins__["b"] = 4
a = 2
w = a, b
""", env)
print(env["v"], env["w"])
