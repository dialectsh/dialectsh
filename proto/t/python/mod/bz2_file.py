# SPDX-License-Identifier: MIT
import bz2, io, os, tempfile
text = b''.join(b'%05d: some text for BZ2File\n' % i for i in range(3000))
with tempfile.TemporaryDirectory() as d:
    p = os.path.join(d, 'data.bz2')
    with bz2.BZ2File(p, 'w', compresslevel=2) as f:
        print(f.write(text[:5000]), f.tell(), f.mode, f.writable(), f.readable(), f.seekable())
    with bz2.open(p, 'ab') as f:
        f.writelines([text[5000:], b''])
    with open(p, 'rb') as raw:
        print(raw.read().count(b'BZh2'))
    with bz2.open(p) as f:
        print(f.read(10), f.peek(1)[:5], f.readline(), f.tell(), f.name == p, f.mode)
        print(f.seek(-5, 2), f.read(), f.seek(100), f.read(5), f.seek(-10, 1), f.read(10))
        print(f.seek(10 ** 7), f.read(), f.seek(-3), f.tell())
        b = bytearray(7)
        print(f.readinto(b), bytes(b), f.read1(4))
        print(len(f.readlines()), f.read())
    print(f.closed, f.mode)
    for call in (lambda: f.read(), lambda: f.name, f.fileno, f.seekable):
        try:
            call()
        except ValueError as e:
            print('ValueError', e)
    with bz2.open(p, 'rt', encoding='ascii') as f:
        lines = list(f)
        print(len(lines), lines[0], end='')
    with bz2.open(p, 'wt', encoding='utf-16-le', newline='\r\n') as f:
        f.write('caf\xe9\nline\n')
    with bz2.open(p, 'rb') as f:
        print(f.read())
    try:
        bz2.open(p, 'x')
    except FileExistsError:
        print('FileExistsError')
    with open(p, 'wb') as raw:
        raw.write(bz2.compress(b'one ') + bz2.compress(b'two') + b'trailing junk')
    with bz2.BZ2File(p) as f:
        print(f.read())
    with open(p, 'wb') as raw:
        raw.write(bz2.compress(text)[:-20])
    with bz2.BZ2File(p) as f:
        try:
            f.read()
        except EOFError as e:
            print('EOFError', e)
    with open(p, 'wb') as raw:
        raw.write(b'not a bz2 file')
    with bz2.BZ2File(p) as f:
        try:
            f.read()
        except OSError as e:
            print('OSError', e)
bio = io.BytesIO()
with bz2.BZ2File(bio, 'wb') as f:
    f.write(memoryview(text))
print(bz2.decompress(bio.getvalue()) == text, bio.closed)
bio.seek(0)
with bz2.BZ2File(bio) as f:
    print(f.read(3), f.seekable())
for args, kw in [((123,), {}), (('/dev/null', 'z'), {}), (('/dev/null', 'rt'), {}),
                 (('/dev/null',), {'compresslevel': 0}), (('/dev/null', 'r', 3), {})]:
    try:
        bz2.BZ2File(*args, **kw)
    except Exception as e:
        print(type(e).__name__, e)
for mode, kw in [('rbt', {}), ('rb', {'encoding': 'utf-8'}), ('rb', {'newline': '\n'})]:
    try:
        bz2.open('/dev/null', mode, **kw)
    except ValueError as e:
        print('ValueError', e)
with bz2.BZ2File(io.BytesIO(), 'w') as f:
    try:
        f.read()
    except io.UnsupportedOperation as e:
        print('UnsupportedOperation')
    try:
        f.seek(0)
    except io.UnsupportedOperation as e:
        print('UnsupportedOperation', e)
