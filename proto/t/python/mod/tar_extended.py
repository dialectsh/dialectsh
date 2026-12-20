# SPDX-License-Identifier: MIT
import tarfile, io
for fmt in (tarfile.GNU_FORMAT, tarfile.PAX_FORMAT):
    f = io.BytesIO()
    m = tarfile.TarInfo('a' * 140)
    m.pax_headers = {'uid': '123', 'note': 'a' * 110}
    with tarfile.open(fileobj=f, mode='w', format=fmt) as t:
        t.addfile(m)
    f.seek(0)
    with tarfile.open(fileobj=f) as t:
        item = t.getmembers()[0]
        print(item.name == m.name, item.uid, len(item.pax_headers.get('note', '')))
