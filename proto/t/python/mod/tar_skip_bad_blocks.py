# SPDX-License-Identifier: MIT
import io
import tarfile

first = tarfile.TarInfo("one").tobuf()
last = tarfile.TarInfo("two").tobuf()
for skip in (False, True):
    src = io.BytesIO(first + b"x" * 512 + last)
    with tarfile.open(fileobj=src, ignore_zeros=skip) as tar:
        print([(item.name, item.offset) for item in tar.getmembers()])
