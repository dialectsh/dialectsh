# SPDX-License-Identifier: MIT
import re, warnings
with warnings.catch_warnings(record=True) as seen:
    warnings.simplefilter('always')
    for p in (r'[a&&b]', r'[a||b]', r'[[a]', r'[a\&\&b]'):
        re.compile(p)
print([str(w.message) for w in seen])
