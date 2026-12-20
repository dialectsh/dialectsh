# SPDX-License-Identifier: MIT
from email.parser import Parser

for suffix in ("", "\n", "\n\n"):
    msg = Parser().parsestr("Content-Type: multipart/mixed; boundary=z\n\n--z\n\nbody" + suffix)
    print(repr(msg.get_payload(0).get_payload()))
