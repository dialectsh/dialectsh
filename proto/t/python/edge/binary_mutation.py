# SPDX-License-Identifier: MIT
"""Bytearray aliasing, iterator state, extended slices and failing conversions."""

a = bytearray(b'abcdef')
alias, snapshot, copy = a, bytes(a), a.copy()
a[0], a[-1] = 0, 255
a[2:4] = a
print(a, alias, snapshot, copy)
a[::-1] = a
a[2::3] = []
del a[-1:1:-2]
print(a, a[::2], type(a[:]))
a.extend(a)
try:
    a += a
except BufferError:
    print("self export", a)
a += bytes(a)
a *= 2
print(a is alias, a, bytes(a))
a *= -3
print(alias, a is alias)
a.extend(range(3))
a.insert(-100, 8)
a.insert(50, 23)
a.reverse()
print(a.pop(-2), a.remove(2), a)
it = iter(a)
print(type(iter(snapshot)), type(it), next(it), it.__length_hint__())
a[1] = 99
a.append(11)
print(it.__length_hint__(), list(it))
a.append(12)
print(it.__length_hint__(), list(it))
a.clear()
a.extend(b'abcdef')


def broken():
    yield 1
    yield 256


for operation in (lambda: a.__setitem__(slice(1, 3), broken()),
                  lambda: a.__setitem__(slice(None, None, 2), [2]),
                  lambda: a.extend(broken()), lambda: a.append(-1),
                  lambda: a.insert(0, 256), lambda: a.remove(45),
                  lambda: a.pop(100), lambda: a.__setitem__(slice(None), 2)):
    try:
        operation()
    except Exception as exc:
        print(type(exc).__name__, a)


class MutatingIndex:
    def __index__(self):
        a.clear()
        a.extend(b'xyz')
        return -1


a[MutatingIndex()] = 42
print(a)
a[1:2] = (v for v in a)
print(a)
try:
    snapshot[0] = 1
except TypeError:
    print('immutable')
