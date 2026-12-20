# SPDX-License-Identifier: MIT
import io, tarfile
buf = io.BytesIO()
with tarfile.open(fileobj=buf, mode="w") as t:
    member = tarfile.TarInfo("dir")
    member.type = tarfile.DIRTYPE
    member.size = 10
    t.addfile(member)
    t.addfile(tarfile.TarInfo("after"))
    for bad in (member.replace(uid=None), member.replace(gname=None)):
        try:
            t.addfile(bad)
        except ValueError as exc:
            print(exc)
    f = tarfile.TarInfo("no_data")
    f.size = 1
    try:
        t.addfile(f)
    except ValueError:
        print("missing")
buf.seek(0)
print(tarfile.is_tarfile(buf), buf.tell())
with tarfile.open(fileobj=buf) as t:
    print(t.getnames())
try:
    with t:
        pass
except OSError:
    print("closed")
