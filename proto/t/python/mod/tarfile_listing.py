# SPDX-License-Identifier: MIT
import io
import tarfile
from contextlib import redirect_stdout

with tarfile.open(fileobj=io.BytesIO(), mode='w') as archive:
    item = tarfile.TarInfo('docs')
    item.type = tarfile.DIRTYPE
    item.mtime = None
    out = io.StringIO()
    with redirect_stdout(out):
        archive.list([], members=[item])
        archive.list(members=[item])
    print(repr(out.getvalue()))
