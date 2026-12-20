# SPDX-License-Identifier: MIT
import tarfile, io
blob = io.BytesIO()
with tarfile.open(fileobj=blob, mode="w") as archive:
    item = tarfile.TarInfo("file")
    item.pax_headers = {"GNU.sparse.map": "2,2,7,1", "GNU.sparse.size": "10"}
    item.size = 3
    archive.addfile(item, io.BytesIO(b"abc"))
    archive.addfile(tarfile.TarInfo("after"))
blob.seek(0)
with tarfile.open(fileobj=blob) as archive:
    item = archive.next()
    print(item.size, archive.extractfile(item).read(), archive.next().name)
    import tempfile
    with tempfile.TemporaryDirectory() as d:
        archive.extract(item, d, filter="data")
        with open(d + "/file", "rb") as f:
            print(f.read())
