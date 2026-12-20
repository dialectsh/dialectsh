# SPDX-License-Identifier: MIT
import base64 as b, binascii
s = b'\xfb\xffhello\0\0'
for n in ('b16','b32','b32hex','b64','urlsafe_b64','a85','b85'):
    x = getattr(b,n+'encode')(s)
    print(x, getattr(b,n+'decode')(x))
print(b.encodebytes(s*7), b.decodebytes(b.encodebytes(s)))
print(b.b64decode(b.b64encode(s,b'-_'),altchars=b'-_',validate=True))
try:
    b.b64decode('!!',validate=True)
except binascii.Error as e:
    print(e)
print(b.a85encode(bytes(4)+b'    ',foldspaces=True,adobe=True))
for text in ('A=', 'AA===', 'AA==!', 'AA==a', 'AAAA='):
    try:
        b.b64decode(text,validate=True)
    except binascii.Error as e:
        print(e)
