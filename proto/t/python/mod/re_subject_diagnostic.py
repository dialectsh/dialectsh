# SPDX-License-Identifier: MIT
import re
for obj in (123, type, []):
    try:
        re.search('x', obj)
    except TypeError as exc:
        print(exc)
