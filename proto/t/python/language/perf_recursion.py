# SPDX-License-Identifier: MIT
"""Recursion depth and frames on the direct-call path."""
import sys
def depth(n):
    return 0 if n == 0 else 1 + depth(n - 1)
print(depth(500))
def forever(n):
    return forever(n + 1)
try:
    forever(0)
except RecursionError:
    print("RecursionError")
print(depth(200))
def fib(n):
    return n if n < 2 else fib(n - 1) + fib(n - 2)
print(fib(18))
def bad(n):
    if n == 0:
        raise ValueError("bottom")
    return bad(n - 1)
try:
    bad(50)
except ValueError as e:
    tb = e.__traceback__
    n = 0
    while tb:
        n += 1
        tb = tb.tb_next
    print("frames", n)
def loc(a, b=1):
    c = a + b
    return sorted(locals().items())
print(loc(2))
