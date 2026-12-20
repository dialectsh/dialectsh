# SPDX-License-Identifier: MIT
def chain(rows):
    for row in rows:
        yield from row
it = chain([[1], [], [2, 3]])
print(next(it), list(it), next(it, "end"))
