# SPDX-License-Identifier: MIT
"""Native scalars and row strides must address the same backing bytes."""

a = bytearray(12)
v = memoryview(a)
m = v.cast("@H", [2, 3])
for i in range(6):
    m[i // 3, i % 3] = i + 257
print(m[-1, -2], m.tolist(), m.nbytes, m.shape, m.strides)
rev = m[::-1]
print(rev.c_contiguous, rev.f_contiguous, rev.tolist(), rev.strides)
print(rev.tobytes("F") == m.cast("B").cast("H").tobytes("C"))
assert rev.tobytes("F") == b"".join(v[i:i + 2].tobytes() for i in [6, 0, 8, 2, 10, 4])
linear = v.cast("H")
linear[::-1] = linear
print(m.tolist())
assert m[:0] == v.cast("H", (3, 2))[:0]
scalar = v[:8].cast("Q", ())
scalar[...] = 2 ** 64 - 2
print(scalar[()], scalar.tolist(), scalar.shape, scalar[...] is scalar)
scalar.cast("B").cast("q")[0] = -(2 ** 63)
print(scalar[()])
f = v.cast("f")
f[0] = 1e300
print(f[0])
f[0] = float("nan")
print(f == f, f != f, f == v.cast("f"))
f.release()
print(f == f)

class Index:
    def __index__(self):
        return 2

for op in (lambda: v.cast("B", [Index(), 6]), lambda: m[:0].cast("B"),
           lambda: m[:, 1], lambda: m[...], lambda: m[0], lambda: m[1, 3],
           lambda: m.cast("I"), lambda: v.cast("B", [1] * 65), lambda: len(scalar),
           lambda: v.cast("f").__setitem__(0, "2"), lambda: v.cast("B", [2**90])):
    try:
        op()
    except Exception as exc:
        print(type(exc).__name__)
    else:
        raise AssertionError("invalid view operation succeeded")

b = bytearray(b"abc")
memoryview(b)[1:].tobytes()
b.append(100)
tmp = memoryview(b)
del tmp
b.append(101)
print(b)

fib = lambda n: n if n < 2 else fib(n-1) + fib(n-2)
print(fib(10))
a = bytearray(b"ab")
try:
    if memoryview(a)[0] == 97:
        a.append(99)
    print(a)
except BufferError: print("if")
try:
    while memoryview(a)[0] == 97:
        a.append(100)
        break
    print(a)
except BufferError: print("while")
try:
    for x in memoryview(a).tolist():
        a.append(x)
    print(a)
except BufferError: print("for")
