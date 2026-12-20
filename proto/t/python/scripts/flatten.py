# SPDX-License-Identifier: MIT
rows = [[1, 2], [], [3, 4]]
print([x*x for row in rows for x in row if x%2])
