# SPDX-License-Identifier: MIT
# Line reads take an ASCII fast path; it must keep update-mode and decoding invariants.
import os, tempfile
with tempfile.TemporaryDirectory() as d:
    p = d + '/f'
    def make(data):
        with open(p, 'wb') as f:
            f.write(data)
    def show(tag):
        print(tag, open(p, 'rb').read())
    small = b'l1\nl2\nl3\n'
    for mode in ['r+', 'a+']:
        make(small)
        with open(p, mode) as f:
            f.seek(0)
            print(repr(f.readline()))
            f.write('X')
        show(mode + ' readline write')
        make(small)
        with open(p, mode) as f:
            f.seek(0)
            for line in f:
                break
            f.write('Y')
        show(mode + ' iterate write')
    make(small)
    with open(p, 'r+') as f:
        f.readline()
        f.truncate()
    show('readline truncate')
    make(small)
    with open(p, 'r+') as f:
        f.readline()
        f.seek(f.tell())
        f.write('Z')
    show('readline seek write')
    make(small)
    with open(p, 'rb+') as f:
        f.readline()
        f.write(b'B')
    show('binary readline write')
    big = b''.join(b'line %05d\n' % i for i in range(3000))
    make(big)
    with open(p, 'r+') as f:
        f.readline()
        f.seek(f.tell())
        f.write('W')
    print(open(p, 'rb').read(24))
    for data in [b'x\n\xff\xff', b'\xff\n a\n', b'abc\n\xff', b'\xffa', b'\xff\xffb\nc\n']:
        make(data)
        with open(p, errors='ignore') as f:
            print(repr(f.readline()), repr(f.readline()), repr(f.readline()))
        with open(p, errors='ignore') as f:
            print(repr(f.read(1)), repr(f.read(1)), repr(f.read(1)), repr(f.read()))
        with open(p, errors='ignore') as f:
            print(list(f), repr(f.read()))
