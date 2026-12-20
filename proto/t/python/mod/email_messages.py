# SPDX-License-Identifier: MIT
import email
from email import policy
from email.parser import HeaderParser
from email.header import decode_header
from email.mime.text import MIMEText
from email.mime.multipart import MIMEMultipart
from email.utils import parseaddr, formataddr, parsedate_to_datetime, formatdate, make_msgid

s = 'X: a\nX: b\nContent-Type: Text/Plain; charset="UTF-8"\n\nhello'
x = email.message_from_string(s)
print(x.get_all("x"), x.get_content_type(), x.get_param("charset"), x.get_payload())
print(HeaderParser().parsestr(s).items())
y = email.message_from_bytes(s.encode(), policy=policy.default)
print(type(y).__name__, y.get_payload(decode=True))
y["Subject"] = "Test"
print(y.as_string())
z = MIMEMultipart(boundary="test")
z.attach(MIMEText("hello"))
print(z.as_string())
print(email.message_from_string(z.as_string()).get_payload(0).get_payload())
print(decode_header("=?UTF-8?B?SGk=?= =?utf-8?q?_you?="))
print(formatdate(0, usegmt=True), parsedate_to_datetime(formatdate(0)))
print(parseaddr("Joe <joe@example.org>"), formataddr(("Joe, Jr", "joe@example.org")))
print(make_msgid(domain="example.org").endswith("@example.org>"))
