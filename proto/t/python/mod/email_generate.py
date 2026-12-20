# SPDX-License-Identifier: MIT
from email import policy
from email.message import EmailMessage
from email.generator import BytesGenerator
from io import BytesIO

m = EmailMessage()
m['Subject'] = 'one two three four'
m.set_payload('From sender\n')
out = BytesIO()
BytesGenerator(out, policy=policy.SMTP, maxheaderlen=16).flatten(m)
print(out.getvalue())
print(m.as_bytes())
