# SPDX-License-Identifier: MIT
from email import policy
from email.parser import Parser
from email.message import EmailMessage

for text in (
    'plain text',
    'prefix =?utf-8?q?d=C3=A9jeuner?= suffix',
    '=?utf-8?b?w6k=?= =?utf-8?q?cole?=',
):
    message = Parser(policy=policy.default).parsestr('Subject: ' + text + '\n\n')
    print(str(message['Subject']))

message = EmailMessage()
message['Subject'] = 'unicöde'
print(str(message), end='')
print(message.as_string(), end='')
