# SPDX-License-Identifier: MIT
for x in (4, 1.5, "a", b"b", (2,)):
    print(x.__init__(42), x)
values = set(range(20))
print([values.pop() for _ in range(len(values))])
values.update(range(4))
print(sorted(values.pop() for _ in range(len(values))))
