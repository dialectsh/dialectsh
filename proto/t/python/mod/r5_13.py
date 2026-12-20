# SPDX-License-Identifier: MIT
import os
import tempfile

with tempfile.TemporaryDirectory() as directory:
    previous = os.getcwd()
    os.chdir(directory)
    try:
        import zipfile, io
        b = io.BytesIO()
        with zipfile.ZipFile(b, 'w') as z:
            z.writestr('x', b'data')
        b.seek(0)
        r = zipfile.ZipFile(b)
        r.close()
        try:
            r.extractall()
            print(open('x','rb').read())
        except Exception as e:
            print(type(e).__name__)
    finally:
        os.chdir(previous)
