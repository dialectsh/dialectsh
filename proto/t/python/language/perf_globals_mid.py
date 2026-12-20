# SPDX-License-Identifier: MIT
"""globals() and builtins modified while a function runs."""
x = 1
def f():
    out = [x]
    globals()["x"] = 2
    out.append(x)
    del globals()["x"]
    try:
        out.append(x)
    except NameError:
        out.append("gone")
    globals()["x"] = 3
    return out
print(f(), x)
def uses_len():
    return len("ab")
print(uses_len())
import builtins
old = builtins.len
builtins.len = lambda s: 42
print(uses_len())
len = lambda s: -1
print(uses_len())
del len
print(uses_len())
builtins.len = old
print(uses_len())
def loop():
    acc = []
    for i in range(3):
        acc.append(y)
        globals()["y"] = y + 1
    return acc
y = 10
print(loop(), y)
def later():
    return helper()
def helper():
    return "first"
print(later())
def helper():
    return "second"
print(later())
