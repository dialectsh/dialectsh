# SPDX-License-Identifier: MIT
import tarfile
from io import BytesIO

buf = BytesIO()
for mode, name in [('w', 'one'), ('a', 'two')]:
    buf.seek(0)
    with tarfile.open(fileobj=buf, mode=mode) as t:
        t.addfile(tarfile.TarInfo(name))
buf.seek(0)
with tarfile.open(fileobj=buf) as t:
    print(t.getnames())
short = BytesIO(tarfile.TarInfo('missing-end').tobuf())
try:
    tarfile.open(fileobj=short, mode='a')
except tarfile.ReadError:
    print(len(short.getvalue()))
