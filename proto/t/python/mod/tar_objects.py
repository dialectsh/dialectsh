# SPDX-License-Identifier: MIT
import tarfile, io
for mode in ('w', 'w|', 'w:gz'):
    f = io.BytesIO()
    with tarfile.open(fileobj=f, mode=mode) as t:
        m = tarfile.TarInfo("item")
        m.size = 3
        m.uname = 'owner'
        t.addfile(m, io.BytesIO(b'abc'))
    f.seek(0)
    with tarfile.TarFile.open(fileobj=f, mode='r:*') as t:
        print(t.getnames(), t.getmember('item').uname, t.extractfile('item').read())
    print(f.closed)
