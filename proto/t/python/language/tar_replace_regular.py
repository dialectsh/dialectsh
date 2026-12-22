# SPDX-License-Identifier: MIT
import io
import os
import tarfile
import tempfile

with tempfile.TemporaryDirectory() as root:
    data = io.BytesIO()
    with tarfile.open(fileobj=data, mode='w') as archive:
        for content in (b'first', b'second'):
            info = tarfile.TarInfo('entry')
            info.size = len(content)
            archive.addfile(info, io.BytesIO(content))
    path = os.path.join(root, 'entry')
    with open(path, 'wb') as stream:
        stream.write(b'old')
    data.seek(0)
    with tarfile.open(fileobj=data) as archive:
        archive.extractall(root, filter='data')
    with open(path, 'rb') as stream:
        print(stream.read())
