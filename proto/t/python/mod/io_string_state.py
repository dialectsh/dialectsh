# SPDX-License-Identifier: MIT
from io import StringIO

class Lines(StringIO):
    pass

s = Lines("a\rb", newline=None)
print(list(s), repr(s.newlines))
s.close()
s.__init__("new")
print(s.getvalue(), s.closed, s.line_buffering)
raw = StringIO.__new__(StringIO)
try:
    raw.getvalue()
except ValueError as exc:
    print(exc)
raw.__setstate__(("abc", None, 1, None))
print(raw.read())
