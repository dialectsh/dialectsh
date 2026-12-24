# SPDX-License-Identifier: MIT
from email.errors import HeaderParseError
from email.header import decode_header

for text in ["plain", " plain\n folded", "a =?utf-8?q?x=C3=A9_y?= b", "=?utf-8?b?w6k=?= =?utf-8?b?w6k=?=", "=?utf-8?b?w6k?= tail\n more",
             "one\n =?utf-8?q?two?=\n three\n four", "=?UTF-8?Q?a?==?latin-1?q?=E9?=", "é =?utf-8?q?a?= 漢", "=?utf-8?q?a", "", "=??q?x?="]:
    print(ascii(text), decode_header(text))
try:
    decode_header("=?utf-8?b?a?=")
except HeaderParseError as err:
    print(type(err).__name__, err)
