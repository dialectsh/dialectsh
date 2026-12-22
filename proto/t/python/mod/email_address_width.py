# SPDX-License-Identifier: MIT
from email.message import EmailMessage
from email.policy import default
m = EmailMessage(policy=default.clone(max_line_length=20))
m['To'] = 'address@example.test'
m['From'] = 'example-address-here@example.org'
print(repr(m.as_string()))
