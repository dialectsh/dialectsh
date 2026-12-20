# SPDX-License-Identifier: MIT
def totals(values):
    total = 0
    for value in values:
        total += value
        yield total
print(list(totals([1, 3, -2])))
