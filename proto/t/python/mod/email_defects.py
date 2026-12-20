# SPDX-License-Identifier: MIT
from email import message_from_string, policy
from email.errors import MessageDefect

msg = message_from_string('Content-Transfer-Encoding: base64\n\nYQ')
print(msg.get_payload(decode=True), type(msg.defects[0]).__name__)
try:
    message_from_string('Subject: hello\nbody', policy=policy.strict)
except MessageDefect as exc:
    print(type(exc).__name__)
