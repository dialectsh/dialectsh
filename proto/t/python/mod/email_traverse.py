# SPDX-License-Identifier: MIT
from email import message_from_string, policy

msg = message_from_string("""Subject: test
Content-Type: multipart/mixed; boundary=b

--b

hello
--b
Content-Disposition: attachment

extra
--b--
""", policy=policy.default)
print([p.get_content_type() for p in msg.walk()])
print(msg.get_body().get_payload(), [p.get_payload() for p in msg.iter_attachments()])
msg.clear_content()
print(msg.items(), msg.get_payload())
msg.clear()
print(len(msg))
