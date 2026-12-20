# SPDX-License-Identifier: MIT
"""One-dimensional buffer formats, live strided slices and conversions."""

source = b'123\x00\xff'
v = memoryview(object=source)
print(type(v), isinstance(v, memoryview), v.obj is source)
print(v.format, v.shape, v.strides, v.suboffsets, v.ndim, v.itemsize, v.nbytes, v.readonly)
print(v.c_contiguous, v.f_contiguous, v.contiguous, len(v), v[0], v[-1], v[1,])
print(v.tolist(), list(reversed(v)), type(iter(v)), 255 in v, b'1' in v)
print(v.hex(), v.hex(':', 2), v.tobytes(order='F'), bytes(v), bytearray(v))
print(v == source, v == bytearray(source), hash(v) == hash(source))
print({v: 'one', source: 'two'}[source], {source: 'three'}[v])
print(b'%b:%s' % (v, v[::-1]), b'>' + v, b'|'.join([v, v[:1]]))
print(v[1:3] in b"023", b'123'.find(v[:2]), b'123'.startswith(v[:1]))
print(int(v[1:3]), float(v[:3]), int.from_bytes(v[1::-1]), str(v[:3], 'ascii'))
for child in (v[::-1], v[1::2], v[::2][::-1], v[1:1], v[3:4:2]):
    print(child.obj is source, child.shape, child.strides, child.contiguous, bytes(child), child.hex())
    print(child.tobytes(), child == child.tobytes(), hash(child) == hash(child.tobytes()))
    print(memoryview(child).tolist())
for fmt in ("b", "B", "c", "?", "@B"):
    child = v.cast(fmt, shape=[5])
    print(child.format, child.tolist(), child.tobytes(), child == v)
    print(child.cast('B').tolist())
match v[::2]:
    case [first, *middle, last]:
        print(first, middle, last)
for action in (lambda: memoryview("abc"), lambda: int(v[:1], 10), lambda: int(v[::-1]),
               lambda: v[10], lambda: v.cast("z"), lambda: v[::-1].cast("B"),
               lambda: v.cast("B", [2]), lambda: v.tobytes("x"), lambda: v.__setitem__(1, 0),
               lambda: b"xyz".find(v[::2]), lambda: hash(v.cast("?"))):
    try:
        action()
    except Exception as exc:
        print(type(exc).__name__)
