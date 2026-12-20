# SPDX-License-Identifier: MIT
"""Native string method dispatch must respect str subclasses and shadowing."""
class S(str):
    def upper(self):
        return "custom upper"
    def split(self, sep=None):
        return ["custom"]
s = S("abc")
print(s.upper(), s.split(), s.lower(), s.strip("a"))
print([S("x").upper() for _ in range(2)])
class T(str):
    pass
t = T("hi")
print(t.upper(), type(t.upper()).__name__)
T.upper = lambda self: "late"
print(t.upper())
x = "abc"
print(x.upper(), x.replace("b", "B"), x.startswith(("z", "a")), "-".join(["a", "b"]))
up = str.upper
print(up("q"), [m("q") for m in (str.upper, str.title)])
try:
    "abc".upper(1)
except TypeError:
    print("TypeError")
try:
    "abc".nosuch()
except AttributeError:
    print("AttributeError")
f = "a,b".split
print(f(","))
print("x".__class__.upper("y"))
class U(str):
    def __getattribute__(self, name):
        if name == "lower":
            return lambda: "intercepted"
        return str.__getattribute__(self, name)
print(U("A").lower(), U("A").upper())
