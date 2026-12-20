# SPDX-License-Identifier: MIT
import gzip, os, tempfile
with tempfile.TemporaryDirectory() as d:
    p = d + '/f'
    with open(p, 'w') as f:
        f.write('keep')
    for kw in [dict(encoding='utf-8'), dict(errors='strict'), dict(newline='\n')]:
        try:
            gzip.open(p, 'wb', **kw)
        except ValueError as e:
            print(e)
        print(repr(open(p).read()))
    with gzip.open(p, 'wb', compresslevel=-1) as f:
        f.write(b'default level')
    with gzip.open(p, 'rb', compresslevel=99) as f:
        print(f.read())
    with gzip.open(p, 'wb', encoding=None, errors=None, newline=None) as f:
        f.write(b'none is fine')
    with gzip.open(p) as f:
        print(f.read())
