# SPDX-License-Identifier: MIT
import io, tarfile
info = tarfile.TarInfo('plain')
data = info.tobuf() + bytes(1024)
with tarfile.open(fileobj=io.BytesIO(data), encoding='ascii') as t:
    m = t.getmember('plain')
    print(m.isfile(), m.isdir(), m.issym(), m.size)
