# SPDX-License-Identifier: MIT
import tarfile as t

for tag in (t.DIRTYPE, t.AREGTYPE, t.BLKTYPE, t.CHRTYPE):
    item = t.TarInfo("node")
    item.type = tag
    item.devmajor, item.devminor = 7, 9
    header = item.tobuf()
    parsed = t.TarInfo.frombuf(header, "ascii", "strict")
    d = parsed.get_info()
    print(d["name"], d["type"], d["devmajor"], d["devminor"], d["chksum"] > 0)

for data in (b"", b"x", bytes(512), b"x" * 512):
    try:
        t.TarInfo.frombuf(data, "ascii", "strict")
    except t.HeaderError as e:
        print(type(e).__name__)

import io

directory = t.TarInfo("folder")
directory.type = t.DIRTYPE
global_header = t.TarInfo("global")
global_header.type = t.XGLTYPE
global_header.size = 9
raw = global_header.tobuf() + b"9 uid=12\n".ljust(512, b"\0")
raw += directory.tobuf() + bytes(1024)
with t.open(fileobj=io.BytesIO(raw)) as archive:
    member = archive.getmember("folder/")
    print(member.offset, member.uid)
