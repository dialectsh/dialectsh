# SPDX-License-Identifier: MIT
import tarfile
import io

for n in (153, 154):
    name = 'x' * n + 'é/' + 'y' * 100
    try:
        block = tarfile.TarInfo(name).tobuf(tarfile.USTAR_FORMAT, 'utf8')
    except ValueError:
        print('too long')
    else:
        with tarfile.open(fileobj=io.BytesIO(block + bytes(1024))) as f:
            print(f.next().name == name)
