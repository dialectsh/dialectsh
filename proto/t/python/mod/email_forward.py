# SPDX-License-Identifier: MIT
from email.parser import Parser

msg = Parser().parsestr("Content-Type: message/rfc822\n\nSubject: note\n\nhi")
print(msg.is_multipart(), msg.get_payload(0)["Subject"], msg.get_payload(0).get_payload())
