# SPDX-License-Identifier: MIT
"""List mutation during a for loop over the direct sequence path."""
xs = [1, 2, 3]
out = []
for x in xs:
    out.append(x)
    if x < 4:
        xs.append(x + 3)
print(out)
ys = [1, 2, 3, 4, 5, 6]
for y in ys:
    ys.remove(y)
print(ys)
zs = [0, 1, 2, 3]
seen = []
for z in zs:
    seen.append(z)
    if z == 1:
        zs[:] = [9]
print(seen, zs)
t = (1, 2)
for v in t:
    t = (5, 6, 7)
print(v, t)
s = "ab"
r = []
for ch in s:
    s += "c"
    r.append(ch)
print(r)
ws = [1, 2, 3]
for w in ws:
    del ws[0]
print(ws, w)
class L(list):
    def __iter__(self):
        return iter([42])
print([x for x in L([1, 2])])
class Seq:
    def __getitem__(self, i):
        if i > 2:
            raise IndexError
        return i * i
print(list(x for x in Seq()))
