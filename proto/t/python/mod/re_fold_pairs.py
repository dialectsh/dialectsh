# SPDX-License-Identifier: MIT
import re
for p in ('ﬅ', '[ﬅ]', '[ﬄ-ﬅ]'):
    print([bool(re.fullmatch(p, s, re.I)) for s in ('ﬆ', 'st')])
