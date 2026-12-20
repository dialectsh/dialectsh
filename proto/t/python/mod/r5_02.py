# SPDX-License-Identifier: MIT
import io, tarfile
b = io.BytesIO()
with tarfile.open(fileobj=b, mode='w') as t:
    m = tarfile.TarInfo('x')
    m.size = 3
    try:
        t.addfile(m)
        print('accepted')
    except Exception as e:
        print(type(e).__name__)
b.seek(0)
with tarfile.open(fileobj=b) as t:
    print(t.extractfile('x').read() if t.getnames() else 'empty')
