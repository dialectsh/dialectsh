# SPDX-License-Identifier: MIT
import tarfile, io

info = tarfile.TarInfo("notes")
info.size = 10
with tarfile.open(fileobj=io.BytesIO(info.tobuf() + b"ab")) as archive:
    member = archive.next()
    print(member.name, member.size)
    for op in (archive.extractfile(member).read, archive.next):
        try:
            op()
        except tarfile.ReadError as exc:
            print(exc)
