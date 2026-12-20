# SPDX-License-Identifier: MIT
d = {}
keys, values, items = d.keys(), d.values(), d.items()
print(bool(keys), len(values), list(items))
d["a"] = False
d["b"] = 2
print(list(keys), list(values), list(items))
d["a"] = 3
print(list(keys), list(values), list(items))
it = iter(items)
print(next(it))
del d["a"]
try:
    next(it)
except RuntimeError:
    print("mutated")
print(list(keys), "b" in keys, 2 in values, ("b", 2) in items)
