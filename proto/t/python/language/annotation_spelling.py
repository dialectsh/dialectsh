# SPDX-License-Identifier: MIT
"""The compiler normalizes grouping, operators, literals and type arguments."""

from __future__ import annotations

a: (((Unbound)))
b: tuple[ int ,str|None, ... ]
c: f(1,*xs, y = 2, **kw)
d: "forward reference"
e: 'a' "b"
f: b"\xff\000"
g: tuple[*Ts, int]
h: Something[
    list[str],  # ignore comments and indentation
    Ellipsis,
    slice_[:n, 1::2]
]
i: (a + b) * (c - (d - e))
j: a ** b ** c + x ** -2
k: a or b and not c
l: a if b else c if d else e
m: lambda a, /, b=1, *args, c=None, **kw: (a, b)
n: {x: f(y) for x, y in rows if ok(x)}
o: [v * 2 for v in rows]
p: call(v for v in xs)
q: f"prefix {x!r:03} {y=}"
r: {"value": (True, None, False), **extra}
s: (0x1234, 1_000, 1.0, 3j, 1e500, 1e500j)
t: (a == b) != (c is not d)
u: (lambda: (x := Missing))
v: Box[()]
w: Box[T,]
x: Box[*Ts]
y: [*values, *more]
z: (1).bit_count
print(__annotations__)
