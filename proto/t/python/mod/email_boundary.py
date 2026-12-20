# SPDX-License-Identifier: MIT
import random
from email.generator import Generator
from email.mime.multipart import MIMEMultipart
from email.mime.text import MIMEText
random.randrange = lambda *args: 73
key = Generator._make_boundary()
m = MIMEMultipart()
m.attach(MIMEText("--" + key + "\n--" + key + ".0--\n"))
print(m.get_boundary(), key + ".1" in m.as_string(), m.get_boundary() == key + ".1")
