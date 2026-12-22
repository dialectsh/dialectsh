# SPDX-License-Identifier: MIT
import io
import tarfile

buf = io.BytesIO()
item = tarfile.TarInfo('café')
item.uname = 'Zoë'
with tarfile.open(fileobj=buf, mode='w', format=tarfile.GNU_FORMAT,
                  encoding='latin1', errors='strict') as archive:
    archive.addfile(item)
for codec in ('latin1', 'ascii'):
    buf.seek(0)
    with tarfile.open(fileobj=buf, encoding=codec) as archive:
        entry = archive.next()
        print(ascii(entry.name), ascii(entry.uname))
try:
    item.tobuf(tarfile.USTAR_FORMAT, 'ascii', 'strict')
except UnicodeError:
    print('strict')
