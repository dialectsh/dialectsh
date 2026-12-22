# SPDX-License-Identifier: MIT
import bz2, pickle
text = b''.join(b'line %d of the bz2 test\n' % i for i in range(5000))
for level in (1, 5, 9):
    data = bz2.compress(text, level)
    print(level, data[:4], bz2.decompress(data) == text)
print(bz2.compress(b''), bz2.decompress(b''))
data = bz2.compress(text)
print(bz2.decompress(data + data) == text * 2, bz2.decompress(data + b'junk') == text)
for bad, what in [(b'not bzip2 at all', 'bad'), (data[:-10], 'truncated'), (b'junk' + data, 'prefix')]:
    try:
        bz2.decompress(bad)
    except Exception as e:
        print(what, type(e).__name__, e)
c = bz2.BZ2Compressor(3)
parts = [c.compress(text[i:i + 999]) for i in range(0, len(text), 999)]
parts.append(c.flush())
print(bz2.decompress(b''.join(parts)) == text)
for call in (c.flush, lambda: c.compress(b'x')):
    try:
        call()
    except ValueError as e:
        print('ValueError', e)
for args in ((0,), (10,)):
    try:
        bz2.BZ2Compressor(*args)
    except ValueError as e:
        print('ValueError', e)
d = bz2.BZ2Decompressor()
out = []
for i in range(0, len(data), 101):
    out.append(d.decompress(data[i:i + 101]))
print(b''.join(out) == text, d.eof, d.needs_input, d.unused_data)
try:
    d.decompress(b'more')
except EOFError as e:
    print('EOFError', e)
d = bz2.BZ2Decompressor()
first = d.decompress(data + b'tail', 1000)
print(len(first), d.needs_input, d.eof)
rest = [first]
while not d.eof:
    rest.append(d.decompress(b'', 30000))
print(b''.join(rest) == text, d.unused_data, d.needs_input)
d = bz2.BZ2Decompressor()
try:
    d.decompress(b'BZh9' + b'\x00' * 40)
except OSError as e:
    print('OSError', e, d.needs_input, d.eof)
try:
    d.decompress(b'')
except ValueError as e:
    print('ValueError', e)
for obj in (bz2.BZ2Compressor(), bz2.BZ2Decompressor()):
    try:
        pickle.dumps(obj)
    except TypeError as e:
        print('TypeError', e)
print(bz2.BZ2Decompressor().decompress(memoryview(data)) == text)
print(bz2.compress(bytearray(b'abc')) == bz2.compress(b'abc'))
