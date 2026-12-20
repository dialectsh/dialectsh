# SPDX-License-Identifier: MIT
import io, tarfile

data = bytes(512) + b'!' * 512 + tarfile.TarInfo('entry').tobuf() + bytes(1024)
for flag in ([], [1]):
    with tarfile.open(fileobj=io.BytesIO(data), ignore_zeros=flag) as archive:
        print([(item.name, item.offset) for item in archive])
