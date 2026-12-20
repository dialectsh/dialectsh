# SPDX-License-Identifier: MIT
from email.message import EmailMessage
m = EmailMessage()
m['Subject'] = 'old'
try:
    m['Subject'] = 'new'
except Exception as e:
    print(type(e).__name__)
print(len(m))
from email import policy
n = EmailMessage(policy=policy.compat32)
n['Subject'] = 'one'
n['subject'] = 'two'
print(n.get_all('subject'))
