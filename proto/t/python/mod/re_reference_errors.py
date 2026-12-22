# SPDX-License-Identifier: MIT
import re
for text in ('(?P<word>(?P=word))', '(?-z:x)', '(?<=(?(1)x|y))(x)'):
    try:
        re.compile(text)
    except re.PatternError as exc:
        print(exc.msg, exc.pos)
