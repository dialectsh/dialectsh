# SPDX-License-Identifier: MIT
import io
b = io.BytesIO(b'abc')
with b.getbuffer() as v:
    v[1] = 90
    try:
        b.write(b'X')
    except BufferError:
        print("locked")
a = bytearray(2)
print(b.readinto(a), a, b.read1(), b.getvalue())
b = io.BytesIO()
f = io.TextIOWrapper(b, encoding='utf-8', newline='\r\n')
print(f.readable(),f.writable(),f.seekable(),f.write("café\n"))
f.flush()
print(b.getvalue())
f.seek(0)
print(repr(f.read()), f.detach() is b)
s = io.StringIO('ab')
print(s.isatty(),s.seekable(),s.readable(),s.writable())
s = io.StringIO('a\r\nb\rc\n', newline=None)
print(s.newlines, repr(s.getvalue()))
