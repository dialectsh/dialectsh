# SPDX-License-Identifier: MIT
"""Class attributes changed after first access, methods replaced on the instance."""
class A:
    k = 1
    def m(self):
        return "A.m"
a = A()
out = []
for i in range(4):
    out.append(a.k)
    if i == 1:
        A.k = 2
    if i == 2:
        a.k = 3
print(out, a.k, A.k)
del a.k
print(a.k)
r = []
for i in range(3):
    r.append(a.m())
    if i == 0:
        A.m = lambda self: "patched"
    if i == 1:
        a.m = lambda: "instance"
print(r)
del a.m
print(a.m())
def f(x):
    return x.m()
class B(A):
    pass
b = B()
print([f(b) for _ in range(2)])
B.m = lambda self: "B.m"
print(f(b), f(a))
