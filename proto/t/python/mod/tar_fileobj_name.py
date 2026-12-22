# SPDX-License-Identifier: MIT
import io, tarfile, os

buf = io.BytesIO()
buf.name = ''
with tarfile.open(fileobj=buf, mode='w') as archive:
    print(archive.name)
buf.seek(0)
buf.name = b'data.tar'
with tarfile.open(fileobj=buf) as archive:
    print(archive.name == os.path.abspath(buf.name))
