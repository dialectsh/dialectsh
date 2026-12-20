# SPDX-License-Identifier: MIT
import gzip, tarfile, tempfile
with tempfile.TemporaryDirectory() as d:
    with open(d + '/data', 'wb') as f:
        f.write(b'hello')
    with tarfile.open(d + '/out.gz', 'w:gz') as t:
        t.add(d + '/data', arcname='x')
    with gzip.open(d + '/out.gz', 'rb') as f:
        raw = f.read()
        print(len(raw), raw[-1024:] == bytes(1024), b'hello' in raw)
