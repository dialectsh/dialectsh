# SPDX-License-Identifier: MIT
"""Exports survive parent release and permit overlapping fixed-size writes."""

a = bytearray(b'abcde')
v = memoryview(a)
child = v[::-2]
readonly = child.toreadonly()
print(child.tolist(), readonly.readonly, readonly.obj is a)
child[1] = 0xff
a[0] = 0
print(a, readonly.tolist())
v[::2] = child
print(a, v.tolist(), child.tolist(), readonly.tolist())
a[1:4] = b'XYZ'
a.reverse()
print(v.tobytes(), readonly.tobytes())
with v.cast("b") as signed:
    signed[0] = -128
    print(signed[0], v[0])
with v.cast("c") as chars:
    chars[-1] = b'!'
    print(chars.tolist())
with v.cast("?") as flags:
    flags[2] = []
    print(flags.tolist(), a)
for action in (lambda: a.append(1), lambda: a.extend([2, 3]), lambda: a.clear(),
               lambda: a.pop(), lambda: a.__delitem__(slice(1, 3)), lambda: a.insert(0, 7),
               lambda: a.__iadd__(b'a'), lambda: a.__imul__(2), lambda: a.__init__(b'x'),
               lambda: a.__setitem__(slice(None), b''), lambda: v.__setitem__(slice(None), b'1'),
               lambda: v.__setitem__(slice(None), [1, 2]), lambda: v.__setitem__(1, 256),
               lambda: readonly.__setitem__(1, 7), lambda: hash(v), lambda: hash(readonly)):
    try:
        action()
    except Exception as exc:
        print(type(exc).__name__, a)

print(v.release(), v.release(), v == v, v == child)
for action in (lambda: len(v), lambda: v.obj, lambda: bytes(v), lambda: v[0], lambda: v.tolist(),
               lambda: memoryview(v), lambda: v.__enter__(), lambda: a.clear()):
    try:
        action()
    except Exception as exc:
        print(type(exc).__name__)
print(child.tolist(), readonly.tolist())
child.release()
try:
    a.append(1)
except BufferError:
    print("readonly export")
readonly.release()
a.append(1)
print(a)
try:
    with memoryview(a) as outer:
        with memoryview(outer) as inner:
            inner[1:3] = b'AB'
            raise LookupError()
except LookupError:
    a.extend(b'!')
    print(a)
