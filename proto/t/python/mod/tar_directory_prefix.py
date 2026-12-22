# SPDX-License-Identifier: MIT
import io
import tarfile

folder = tarfile.TarInfo("d" * 115)
folder.type = tarfile.DIRTYPE
header = folder.tobuf(tarfile.USTAR_FORMAT)
print(header[:100] == bytes(100))
with tarfile.open(fileobj=io.BytesIO(header + bytes(1024))) as stream:
    print(stream.getmember(folder.name + "/").name == folder.name)
