# SPDX-License-Identifier: MIT
import tarfile

entry = tarfile.TarInfo("café")
entry.uid = 1 << 24
entry.mtime = 10.75
info = entry.get_info()
raw = entry.create_pax_header(info, encoding="utf-8")
print(info["name"], info["mtime"], info["uid"])
print(raw[512:1024].rstrip(b"\0"))
print(raw[1024:1124].rstrip(b"\0"))
