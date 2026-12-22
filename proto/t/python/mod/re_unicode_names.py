# SPDX-License-Identifier: MIT
import re
print(re.findall(r'[\N{latin capital letter a}-\N{LATIN CAPITAL LETTER C}]', 'ABCX'))
print(bool(re.match(r'\N{BLACK STAR}', '★')))
for p in (r'\N{}', r'\N{UNKNOWN NAME}'):
    try:
        re.compile(p)
    except re.PatternError as exc:
        print(exc.msg, exc.pos)
