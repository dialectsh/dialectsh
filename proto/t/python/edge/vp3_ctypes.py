# SPDX-License-Identifier: MIT
import ctypes as c

chars = c.c_char * 6
print(chars is 6 * c.c_char, c.sizeof(chars), c.sizeof(c.c_int()))
buf = c.create_string_buffer(b'abcdefghijkl')
view = chars.from_buffer(buf, 2)
view.value = b'ab'
print(buf.raw, view.value, bytes(view), view[::-1])
view.value *= 2
print(buf.raw, view.raw)
view.raw = b'Z'
view[1::2] = b'123'
print(buf.raw, list(view))
nested = (c.c_char * 3).from_buffer(view, 1)
nested[1] = 65
print(view.raw, buf.value, nested.raw)
data = bytearray(b'abcdefghi')
actual = chars.from_buffer(memoryview(data)[1:], 2)
copy = chars.from_buffer_copy(data, 3)
actual.value = b'abc'
print(data, actual.value, copy.value)
data[4] = ord('!')
print(bytes(actual), copy.raw)
for bad in (b'abcdefg', bytearray(b'xyz'), memoryview(bytearray(20))[::2]):
    try:
        chars.from_buffer(bad)
    except Exception as e:
        print(type(e).__name__)
numbers = (3*c.c_int)(1, -3, 0)
numbers[2] = 2**32 + 55
number = c.c_int.from_buffer(numbers, 4)
print(number.value, numbers[:])
number.value = 25
print(bytes(numbers), c.sizeof(numbers))
memoryview(actual).cast("B")[1] = ord("x")
print(data)
try:
    data.append(1)
except BufferError:
    print("exported")
