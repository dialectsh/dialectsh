# SPDX-License-Identifier: MIT
import gzip, tempfile
with tempfile.TemporaryDirectory() as d:
    p = d + '/data.gz'
    with gzip.open(p, 'wb') as f:
        print(f.write(b'abc\r\n' * 2000))
    with gzip.open(p, 'at', encoding='utf-8') as f:
        f.write('end')
    with gzip.open(p, 'rt') as f:
        print(len(f.readline()), len(f.read()), repr(f.read()))
