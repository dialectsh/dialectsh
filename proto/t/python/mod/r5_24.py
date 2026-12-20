# SPDX-License-Identifier: MIT
import tarfile, io
b = io.BytesIO()
m = tarfile.TarInfo('a')
with tarfile.open(fileobj=b, mode='w') as t:
    t.addfile(m)
    m.name = 'b'
    t.addfile(m)
    print(t.getnames())
