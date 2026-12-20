# SPDX-License-Identifier: MIT
import os, io, tarfile, tempfile
def select_member(item):
    if not item.name.endswith("ignore"):
        return item.replace(uid=29)
with tempfile.TemporaryDirectory() as d:
    open(d + "/ignore", "wb").close()
    os.symlink("ignore", d + "/alias")
    out = io.BytesIO()
    with tarfile.open(fileobj=out, mode="w") as archive:
        archive.add(d, "folder", filter=select_member)
    out.seek(0)
    with tarfile.open(fileobj=out) as archive:
        for item in archive:
            print(item.name, item.uid, item.issym(), repr(item.linkname))
