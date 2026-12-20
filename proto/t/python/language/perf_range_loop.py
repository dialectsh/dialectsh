# SPDX-License-Identifier: MIT
"""Range and sequence loops: reassigned loop variable, mutation, late bindings."""
out = []
for i in range(5):
    out.append(i)
    i = i * 10
    out.append(i)
print(out, i)
for j in range(3, 0, -1):
    pass
print(j)
for k in range(0):
    pass
try:
    k
except NameError:
    print("k unbound")
n = 3
r = []
for i in range(n):
    n = 10
    r.append(i)
print(r)
big = 2 ** 64
print([x - big for x in range(big, big + 3)])
print(list(range(10, 0, -3)), sum(range(-5, 5, 2)))
fs = [lambda: i for i in range(3)]
print([f() for f in fs])
def gen():
    for i in range(3):
        yield i
        i += 100
        yield i
print(list(gen()))
range = lambda *a: [7, 8]
print([x for x in range(3)])
del range
for i in range(2):
    try:
        continue
    finally:
        print("finally", i)
else:
    print("else")
def inside(n):
    acc = []
    for i in range(n):
        if i == 1:
            i = "skip"
        acc.append(i)
    for i in range(n, n + 2):
        n = -1
        acc.append(i)
    for v in acc[:]:
        if v == "skip":
            acc.remove(v)
    return acc, i, n
print(inside(3))
def mutate():
    xs = [1, 2]
    for x in xs:
        if len(xs) < 5:
            xs.insert(0, 0)
    return xs
print(mutate())
def by_step(a, b, c):
    return [i for i in range(a, b, c)]
print(by_step(0, 10, 4), by_step(5, -5, -3), by_step(0, 0, 1))
try:
    by_step(0, 1, 0)
except ValueError:
    print("ValueError step")
try:
    for i in range(1.5):
        pass
except TypeError:
    print("TypeError float")
class Idx:
    def __index__(self):
        return 3
print(list(range(Idx())))
