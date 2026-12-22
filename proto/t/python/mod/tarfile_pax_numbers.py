# SPDX-License-Identifier: MIT
import io
import tarfile

item = tarfile.TarInfo("big")
item.uid = 1 << 42
item.gid = -1
item.mtime = -3.25
item.pax_headers = {"gid": "7"}
data = item.tobuf() + bytes(1024)
with tarfile.open(fileobj=io.BytesIO(data)) as archive:
    parsed = archive.next()
    print(parsed.uid, parsed.gid, parsed.mtime)
print(item.uid, item.gid, item.mtime)
