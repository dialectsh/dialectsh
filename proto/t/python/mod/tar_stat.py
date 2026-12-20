# SPDX-License-Identifier: MIT
import tarfile, tempfile, os, io
with tempfile.TemporaryDirectory() as d, tarfile.open(fileobj=io.BytesIO(), mode='w') as t:
    with open(d + '/item', 'wb') as f:
        f.write(b'abc')
    os.symlink('item', d + '/link')
    for path in ('item', 'link', '.'):
        m = t.gettarinfo(d + '/' + path, arcname='entry')
        print(m.name, m.size, m.isfile(), m.isdir(), m.issym(), repr(m.linkname))
