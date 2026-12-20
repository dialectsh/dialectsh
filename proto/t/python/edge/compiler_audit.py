# SPDX-License-Identifier: MIT
# Compiler, scoping, postponed annotations, eval/single modes and temp lifetimes.
from __future__ import annotations

try:
    class EarlyClass:
        def f():
            return __class__
        res = f()
except NameError:
    print("early_class_nameerr")

class DelClass:
    def f(self):
        nonlocal __class__
        del __class__
        del __class__

try:
    DelClass().f()
except NameError:
    print("double_del_class_nameerr")

class DelClassDict:
    def f(self):
        nonlocal __classdict__
        del __classdict__
        return __classdict__

try:
    DelClassDict().f()
except NameError:
    print("del_classdict_nameerr")

class EarlyClassDict:
    X = 42

    def f():
        return __classdict__["X"]

    val = f()

print("early_classdict", EarlyClassDict.val)

class MangleGeneric[__T]:
    val = __T

print(MangleGeneric.val.__name__)

def outer_generic():
    def inner[T](x: T) -> T:
        return x
    global T
    T = 1
    return inner(2), T

print(outer_generic())

lines = ["x = 205", "if x == 0:", "    r = 0"]
for i in range(1, 205):
    lines.append(f"elif x == {i}:")
    lines.append(f"    r = {i}")
lines.extend(["else:", "    r = -1", "print(r)"])
exec("\n".join(lines))

ann_set: f"{ {a for a in [1]} }"
ann_dict: f"{ {a: a for a in [1]} }"
print(__annotations__["ann_set"], eval(__annotations__["ann_set"]))
print(__annotations__["ann_dict"], eval(__annotations__["ann_dict"]))

try:
    eval("(1), *[2]")
except SyntaxError:
    print("eval_star_syntaxerr")

code = compile("x = (\n1\n); y = 2", "<test>", "single")
ns = {}
exec(code, ns)
print(ns["x"], ns["y"])

def del_nonlocal_shadow():
    class C:
        nonlocal x
        locals()["x"] = 99
        del x
    x = 1

try:
    del_nonlocal_shadow()
except NameError:
    print("del_nonlocal_nameerr")

class SubStr(str):
    pass

class FmtObj:
    def __format__(self, spec):
        return SubStr("hi")

print(repr(f"x{FmtObj()}y"), type(f"x{FmtObj()}y") is str)
print(repr(f"{FmtObj()}"), type(f"{FmtObj()}") is str)

buf = bytearray(b"abc")
match memoryview(buf)[0]:
    case 97:
        buf.append(100)
match 97:
    case 97 if memoryview(buf)[0] == 97:
        buf.append(101)
match memoryview(buf):
    case _:
        buf.append(102)
_ = [buf.append(103) for _ in [1] if memoryview(buf)[0] == 97]
gen = (memoryview(buf)[0] for _ in [1])
next(gen)
buf.append(104)
try:
    raise ValueError("x")
except (ValueError if memoryview(buf)[0] == 97 else TypeError):
    buf.append(105)
print(buf)
