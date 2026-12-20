# SPDX-License-Identifier: MIT
from email.message import EmailMessage
m = EmailMessage()
m['Subject'] = 'café'
print(m.as_bytes().splitlines()[0])
