# SPDX-License-Identifier: MIT
import time
for s, fmt in [('Sun Jan  2 03:04:05 2022', '%c'), ('01/02/22 03:04:05', '%x %X'), ('UTC', '%Z')]:
    t = time.strptime(s, fmt)
    print(t[:6], t.tm_isdst, t.tm_zone)
