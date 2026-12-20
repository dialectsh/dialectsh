# SPDX-License-Identifier: MIT
import dbm.dumb
import io
import os
import tarfile
import tempfile

with tempfile.TemporaryDirectory() as d:
    name = d + '/db'
    f = dbm.dumb.open(name, 'n')
    f['key'] = b'data'
    os.rename(name + '.dat', name + '.old')
    with open(name + '.dat', 'wb') as h:
        h.write(b'keep')
    f.close()
    with open(name + '.dat', 'rb') as h:
        print(h.read())

    b = io.BytesIO()
    with tarfile.open(fileobj=b, mode='w') as t:
        t.addfile(tarfile.TarInfo('file'))
    b.seek(0)
    with tarfile.open(fileobj=b) as t:
        pass
    for func in (lambda: t.extractall(d, filter='data'),
                 lambda: t.extract('file', d, filter='data'),
                 lambda: t.extractfile('file')):
        try:
            func()
        except Exception as e:
            print(type(e).__name__)
    print(os.path.exists(d + '/file'))
