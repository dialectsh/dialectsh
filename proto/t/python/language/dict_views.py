# SPDX-License-Identifier: MIT
d = {"a": False, "b": "x"}
keys, values, items = d.keys(), d.values(), d.items()
print(keys, values, items)
print(keys.__contains__("a"), ("a", False) in items, ["b", "x"] in items)
print(hasattr(values, "__contains__"))
try:
    [] in keys
except TypeError:
    print("unhashable")
d["a"] = values
print(values)

for mode in ("drop", "replace", "pop", "clear"):
    d = {1: "a", 2: "b"}
    it = iter(d.items())
    print(mode, next(it))
    if mode == "drop":
        del d[1]
    elif mode == "replace":
        del d[2]
    elif mode == "pop":
        d.popitem()
    else:
        d.clear()
        d[1] = "again"
    d[3] = "c"
    print(next(it))
    try:
        print(next(it, "exhausted"))
    except RuntimeError as err:
        print(type(err).__name__, next(it, "exhausted"))
