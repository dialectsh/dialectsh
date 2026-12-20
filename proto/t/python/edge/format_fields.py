# SPDX-License-Identifier: MIT
class Row:
    @property
    def fields(self):
        print("fields")
        return {"name": ["Jan", "Ema"], "width": 6}

r = Row()
print("{0.fields[name][1]!r:>{0.fields[width]}}".format(r))
print("{.fields[name][0]} {}".format(r, 7))
d = {"a": 0, "!": 1, ":": 2, "{": 3, "}": 4, 0: 4, 1: 5, "-1": 7, 2: 9}
print("{d[a]} {d[!]} {d[:]} {d[{]} {d[}]} {d[-1]} {d[01]} {d[٢]}".format(d=d))
class Missing(dict):
    def __missing__(self, key):
        return "<" + key + ">"

print("{row.fields[name][0]} {other}".format_map(Missing(row=r)))
for text in ("{0[0]x}", "{0[]}", "{0[}", "{0.}", "{0[0][}", "{0[a]} {}"):
    try:
        text.format(d)
    except ValueError:
        print("rejected", text)
