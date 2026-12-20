# SPDX-License-Identifier: MIT
from copy import deepcopy
from email.mime.multipart import MIMEMultipart
from email.mime.text import MIMEText

msg = MIMEMultipart()
msg.attach(MIMEText('hello'))
print(deepcopy(msg).get_payload(0).get_payload())
