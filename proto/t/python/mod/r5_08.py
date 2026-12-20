# SPDX-License-Identifier: MIT
from email.message import EmailMessage
m = EmailMessage()
m.set_content('é', charset='iso-8859-1')
print(m.get_payload(decode=True))
print(repr(m.get_payload()), repr(m.get_content()))
print(m.as_bytes().splitlines()[-1])
