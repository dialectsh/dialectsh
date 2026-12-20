# SPDX-License-Identifier: MIT
import io

wrapper = io.TextIOWrapper(io.BytesIO())
print(wrapper.newlines)
for text, newline in [("a\r\nb", None), ("a\nb", "\r\n")]:
    s = io.StringIO()
    s.__setstate__((text, newline, 0, None))
    print(repr(s.getvalue()), repr(s.newlines))
