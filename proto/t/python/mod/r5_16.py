# SPDX-License-Identifier: MIT
import zipfile, io
b = io.BytesIO()
with zipfile.ZipFile(b, 'w') as z:
    z.writestr('x', b'data')
raw = bytearray(b.getvalue())
central = raw.index(b'PK\x01\x02')
raw[7] = raw[central + 9] = 0  # clear UTF-8 flag
raw[30] = raw[central + 46] = 0x82  # CP437 é
print(zipfile.ZipFile(io.BytesIO(raw)).namelist() == ['é'])
