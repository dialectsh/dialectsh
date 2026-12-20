# SPDX-License-Identifier: MIT
import gzip, io
buf = io.BytesIO()
with gzip.GzipFile(fileobj=buf, mode="wb", mtime=7) as f:
    f.write(b"abc")
print(gzip.decompress(buf.getvalue() + gzip.compress(b"d", mtime=0)))
buf.seek(0)
with gzip.open(buf) as f:
    print(f.read(2), f.mtime, f.seek(1), f.read())
