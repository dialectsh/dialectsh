# SPDX-License-Identifier: MIT
import time, pickle

t = time.gmtime(0)
for protocol in range(6):
    copy = pickle.loads(pickle.dumps(t, protocol))
    print(type(copy), copy == t, copy.tm_zone, copy.tm_gmtoff)
