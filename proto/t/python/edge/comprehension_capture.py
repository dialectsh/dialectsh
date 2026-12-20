# SPDX-License-Identifier: MIT
x = "outer"
closures = [lambda: x for x in range(4) if x != 1]
print(x)
print(closures[0]())
print(closures[1]())
print({i: i + 1 for i in range(4) if i > 1}[3])
gen = (x + y for x in (4, 6) for y in (1, 2) if y == 2)
print(next(gen))
print(next(gen))
