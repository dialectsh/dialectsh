# SPDX-License-Identifier: MIT
import io, os, tarfile, tempfile
f = io.BytesIO()
with tarfile.open(fileobj=f, mode='w') as t:
    for name in ('one', 'two'):
        t.addfile(tarfile.TarInfo(name))
f.seek(0)
with tempfile.TemporaryDirectory() as d, tarfile.open(fileobj=f) as t:
    t.extractall(d, members=[t.getmember('two')], filter='data')
    print(os.listdir(d))
    t.extract('one', d, filter='data')
    print(sorted(os.listdir(d)))
