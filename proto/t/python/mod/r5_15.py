# SPDX-License-Identifier: MIT
import zipfile, io
b = io.BytesIO()
with zipfile.ZipFile(b, 'w') as z:
    z.writestr('x', b'data')
try:
    print(zipfile.ZipFile(b).read('x'))
except Exception as e:
    print(type(e).__name__)
