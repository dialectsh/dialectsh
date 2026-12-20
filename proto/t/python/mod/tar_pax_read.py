# SPDX-License-Identifier: MIT
import io, tarfile
buf = io.BytesIO()
with tarfile.open(fileobj=buf, mode="w") as t:
    header = tarfile.TarInfo("defaults")
    header.type = b"g"
    payload = b"15 uname=owner\n"
    header.size = len(payload)
    t.addfile(header, io.BytesIO(payload))
    for name in ("one", "two"):
        t.addfile(tarfile.TarInfo(name))
with tarfile.open(fileobj=io.BytesIO(buf.getvalue())) as t:
    print([x.uname for x in t])
try:
    tarfile.open(fileobj=io.BytesIO(b"wrong" * 200))
except tarfile.ReadError as e:
    print(str(e).splitlines()[0])
