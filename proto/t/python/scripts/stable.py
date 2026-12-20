# SPDX-License-Identifier: MIT
rows = [("a", 2), ("b", 1), ("c", 2)]
print(sorted(rows, key=lambda row: row[1], reverse=True))
