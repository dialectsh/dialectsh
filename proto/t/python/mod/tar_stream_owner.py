# SPDX-License-Identifier: MIT
import tarfile
import io

class Archive(tarfile.TarFile):
    pass

raw = tarfile.TarInfo("x" * 150).tobuf(tarfile.GNU_FORMAT)
src = io.BytesIO(raw + bytes(1024))
with Archive(fileobj=src) as tar:
    print(tar.fileobj is src, len(tar.next().name))
print(src.closed)
try:
    tarfile.open(fileobj=io.BytesIO(raw[:-512]))
except tarfile.ReadError:
    print("missing member")

# Closing a reader closes its owned view, while retaining caller streams.
for codec in ('', 'gz', 'bz2', 'xz'):
    buf = io.BytesIO()
    with tarfile.open(fileobj=buf, mode='w:' + codec) as archive:
        archive.addfile(tarfile.TarInfo('member'))
    payload = buf.getvalue()
    src = io.BytesIO(payload)
    archive = tarfile.open(fileobj=src, mode='r:' + codec)
    view = archive.fileobj
    print(codec or 'plain', archive.next().name, view.closed)
    archive.close()
    print(src.closed, view.closed)

# An extended header without its following member must fail without closing
# the caller's input, including when a partial member header follows it.
for tail in (b'', b'x', bytes(511)):
    src = io.BytesIO(raw[:-512] + tail)
    try:
        tarfile.open(fileobj=src)
    except tarfile.ReadError:
        print('incomplete', len(tail), src.closed)

# File readers own their input regardless of the compression wrapper.
import os
import tempfile
with tempfile.TemporaryDirectory() as directory:
    for codec in ('', 'gz', 'bz2', 'xz'):
        name = os.path.join(directory, 'archive')
        with tarfile.open(name, 'w:' + codec) as archive:
            archive.addfile(tarfile.TarInfo('owned'))
        archive = tarfile.open(name, 'r:' + codec)
        view = archive.fileobj
        print('owned', codec or 'plain', archive.next().name, view.closed)
        archive.close()
        print(view.closed)
