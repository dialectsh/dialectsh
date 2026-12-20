# SPDX-License-Identifier: MIT
import tarfile, io
b = io.BytesIO()
m = tarfile.TarInfo('a')
m.mtime = 123.75
with tarfile.open(fileobj=b, mode='w') as t:
    t.addfile(m)
b.seek(0)
with tarfile.open(fileobj=b) as t:
    print(t.getmember('a').mtime)
