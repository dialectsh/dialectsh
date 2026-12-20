# SPDX-License-Identifier: MIT
for v in [memoryview(b"abcdef")[:1][0:0][::-1], memoryview(b"abcdef")[:0][::-1],
          memoryview(b"abcdef")[:0][::-2], memoryview(b"abcdef")[::-1][6:6]]:
    print(v.shape, v.strides, v.nbytes, v.tobytes(), v.hex(), v == b"", hash(v) == hash(b""))
    dst = bytearray(6)
    try:
        memoryview(dst)[:] = v
    except ValueError:
        print("rejected")
    print(dst)
a = memoryview(b"abcd").cast("B", (2, 2))[0:0]
b = memoryview(b"abcdef").cast("B", (2, 3))[0:0]
print(a == b, a[::-1].tobytes())
