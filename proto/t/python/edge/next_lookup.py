# SPDX-License-Identifier: MIT
class I:
    def __iter__(self): return self
    def __next__(self): return 1

def g():
    yield from I()

a = g()
print(next(a))
for i in I():
    print(i)
    if i == 2 or "done" in globals(): break
    I.__next__ = lambda self: 2
    done = True
print(next(a))

class D:
    def __get__(self, obj, owner):
        print("get")
        return lambda: 1

class A: __next__ = D()
class B:
    def __iter__(self): return A()

print(next(iter(B())))
