# SPDX-License-Identifier: MIT
import base64, binascii, io
for s in (b'a', b'abcd', b'bytes'):
    encoded = base64.z85encode(s)
    print(encoded, base64.z85decode(encoded))
print(binascii.a2b_base64(b'ab==cd'))
out = io.BytesIO()
base64.encode(io.BytesIO(b'foo'), out)
print(out.getvalue())
