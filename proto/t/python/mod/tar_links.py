# SPDX-License-Identifier: MIT
import io, tarfile
buf = io.BytesIO()
with tarfile.open(fileobj=buf, mode="w") as t:
    item = tarfile.TarInfo("data")
    item.size = 3
    t.addfile(item, io.BytesIO(b"abc"))
    for name, kind, target in [("hard", tarfile.LNKTYPE, "data"),
                               ("dir/sym", tarfile.SYMTYPE, "../hard")]:
        link = tarfile.TarInfo(name)
        link.type, link.linkname = kind, target
        t.addfile(link)
buf.seek(0)
with tarfile.open(fileobj=buf) as t:
    with t.extractfile("dir/sym") as f:
        print(f.name, f.mode, f.writable(), f.read(1), f.tell(), f.read())
buf.seek(0)
with tarfile.open(fileobj=buf, mode="r|", stream=True) as t:
    print(t.extractfile(t.next()).read())
    try:
        t.extractfile(t.next())
    except tarfile.StreamError:
        print("link")
    print(t.members)
