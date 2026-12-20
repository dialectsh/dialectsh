# SPDX-License-Identifier: MIT
row = {"items": ["blue", "red"]}
print("{items[1]!r:>10}".format_map(row))
