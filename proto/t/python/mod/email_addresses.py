# SPDX-License-Identifier: MIT
# parseaddr and getaddresses refuse a field that is not exactly the addresses it seems to be, and read the rest.
from email.utils import getaddresses, parseaddr

for text in (
    "alice@example.org<bob@example.com>", "<alice@example.org><bob@example.com>", "alice@example.org)bob@example.com",
    '"a" <a@b>, c@d', "a@b@c", "alice@example.org(<bob@example.com>", '"unclosed <a@b>', "a@[1.2.3.4]", "a@b\nc@d",
    "Alice <alice@example.org>", '"Smith, J." <j.s@x.y>', '"q\\"x" <a@b>', "a@b (comment (nested))", "J. Q. (x) <a@b>",
    "<@r1:u@h>", "a . b @ c . d", '"q\\"x"@h', "A B C", "é <é@x>", "undisclosed:;", "", " ", "<>", "<a@b",
):
    print(ascii(text), ascii(parseaddr(text)), ascii(parseaddr(text, strict=False)))
print(parseaddr(None), parseaddr(["a@b", "c@d"]), parseaddr(5))
for fields in (["a@b, C <c@d>", '"x, y" <e@f>'], ["Group: a@b, c@d;"], ["a@b)", "c@d"], ["a@b c@d"], [], [None, "a@b"]):
    print(fields, getaddresses(fields), getaddresses(fields, strict=False))
