# SPDX-License-Identifier: MIT
import io, tarfile
f = io.BytesIO()
with tarfile.TarFile(fileobj=f, mode='w') as t:
    t.format = tarfile.GNU_FORMAT
    t.addfile(tarfile.TarInfo('x' * 123))
    print(t.offset, len(t.members))
f.seek(0)
with tarfile.open(fileobj=f) as t:
    x = t.next()
    print(x.offset, x.offset_data, t.offset, t.next())
