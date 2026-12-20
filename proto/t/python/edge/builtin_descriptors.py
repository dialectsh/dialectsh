# SPDX-License-Identifier: MIT
print(bool.__new__(bool), bool.__new__(bool, [0]), bool.__mro__)
print(True.__repr__(), False.__or__(True), (2).__add__(3))
print(slice(1).__hash__() == hash(slice(1)), range(3).__getitem__(1))
d = {}
print(d.__or__(None) is NotImplemented, d.__ior__([("k", 7)]) is d)
for view in (d.keys(), d.values(), d.items()):
    m = view.mapping
    d["k"] += 1
    print(m["k"], m == d, type(m).__name__)
    try:
        m["x"] = 2
    except TypeError:
        print("read only")

for size in (1, 2):
    d = dict.fromkeys(range(size), 0)
    if size == 2:
        del d[1]
    it = reversed(d)
    d.clear()
    d[0] = 0
    print(list(it))
