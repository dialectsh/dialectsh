# SPDX-License-Identifier: MIT
print([type(x) for x in (1, 0.3, False, [], (), {}, "s", None, ValueError())])
print(pow(2, 6), pow(4, -1), pow(8, 2, None))
rows = [(2, "a"), (1, "b"), (2, "c")]


def rank(pair):
    print(len(rows))
    return pair[0]


print(rows.sort(key=rank, reverse=True), rows)
try:
    rows.sort(key=lambda pair: rows.append(1) or pair[0])
except ValueError:
    print("changed", rows)

for text in ("", "é🪴.é", "..."):
    print(text.find("", len(text)), text.find("", len(text) + 1))
    print(text.find("é", 1, None), text.find(".", None, -1))
    print(text.replace("", "!"), text.replace("", "#", count=2))
    print(text.replace("é", "ø"), text.replace(".", "%", 1))
