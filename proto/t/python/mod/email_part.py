# SPDX-License-Identifier: MIT
from email.message import MIMEPart, EmailMessage

for part in (MIMEPart(), EmailMessage()):
    part.set_content('example')
    print(isinstance(part, MIMEPart), part['MIME-Version'])
