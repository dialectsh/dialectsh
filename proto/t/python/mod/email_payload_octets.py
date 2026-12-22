# SPDX-License-Identifier: MIT
from email.message import Message
m = Message()
for value in ('ñ', '\udc91', 'é\udc91', '☀\udfff', memoryview(b'raw')):
    m.set_payload(value)
    print(bytes(m.get_payload(decode=True)))
