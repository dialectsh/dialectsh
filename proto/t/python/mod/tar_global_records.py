# SPDX-License-Identifier: MIT
import io
import tarfile

sink = io.BytesIO()
headers = {"comment": "démo", "uid": "42"}
with tarfile.open(fileobj=sink, mode="w", pax_headers=headers) as out:
    out.addfile(tarfile.TarInfo("notes"))
print(sink.getvalue().startswith(tarfile.TarInfo.create_pax_global_header(headers)))
sink.seek(0)
with tarfile.open(fileobj=sink) as archive:
    print(archive.pax_headers == headers, archive.next().uid)
print(sink.closed)
print(tarfile.PAX_NUMBER_FIELDS["mtime"]("0.5"))
