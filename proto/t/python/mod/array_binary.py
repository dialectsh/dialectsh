# SPDX-License-Identifier: MIT
import array
print(array.typecodes)
for c in array.typecodes:
    if c == 'u':
        continue
    a = array.array(c, 'αβ' if c=='w' else [1,2,3])
    print(a, a.itemsize, a[::-1], bytes(a).hex(), memoryview(a).format)
a = array.array('H')
a.fromlist([1,2])
a.append(3)
a.extend(range(3))
a[::2] = a[1::2]
a.frombytes(a.tobytes())
v = memoryview(a)
v[1] = 512
a[-1] = 99
print(v.tolist(), a.tolist(), v.cast('B').tolist())
try:
    a.append(1)
except BufferError:
    print('locked')
v.release()
del a[::3]
print(a, a.pop())
print(bytes(a) == a, a == bytes(a), bytearray(a) == a)
print(memoryview(a) == a, a == memoryview(a))
it = iter(a)
print(list(it))
a.append(42)
print(list(it))
