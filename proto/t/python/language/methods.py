# SPDX-License-Identifier: MIT
xs = [1, 2]
xs.append(3)
xs.insert(-20, 0)
xs.extend(xs)
print(xs.pop(-1))
xs.reverse()
print(xs[0])
print(xs.count(1))
print(xs.index(1))
print((1, 2, 1).count(1))
print((1, 2, 1).index(2))

d = {"a": 1}
print(d.get("missing", False))
print(d.setdefault("b", 2))
d.update({"a": 3}, c=4)
d.update([("e", 5)])
print(d.pop("b"))
print(d.pop("missing", False))
for key in d.keys():
    print(key)
for value in d.values():
    print(value)
for item in d.items():
    print(item[0])
    print(item[1])

s = {1, 2}
s.add(3)
s.remove(1)
print(1 in s)
print(3 in s)

print("|".join(" x\u2003y ".split()))
print("|".join(" x\u2003y ".split(None, 0)))
print("|".join("a..b..".split("..", 1)))
print("abécd".startswith(("ec", "éc"), 2))
print("abécd".endswith("éc", 1, -1))
print("abécd".endswith("", 6))
print(" · hello · ".strip(" ·"))
print("\u2003hi\u2003".strip())

for text in ("", "a\n", "\r\n\r", "à\x85b\u2028c\u2029d", "a\v\f\x1c\x1d\x1e\x1fb"):
    print(text.splitlines(), text.splitlines(keepends=True))
try:
    "no".splitlines(False, keepends=True)
except TypeError:
    print("bad keepends")
print("x\n".splitlines(None), "x\n".splitlines([1]))
