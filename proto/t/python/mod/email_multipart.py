# SPDX-License-Identifier: MIT
from email.message import EmailMessage

msg = EmailMessage()
msg.set_content('plain')
msg.add_alternative('<p>html</p>', subtype='html')
msg.make_mixed(boundary='example')
msg.add_attachment('note')
print(msg.get_boundary(), msg.get_body().get_content().strip())
print([p.get_content_type() for p in msg.walk()])
print([p.get_content_disposition() for p in msg.iter_attachments()])
try:
    msg.make_related()
except ValueError:
    print('invalid')
