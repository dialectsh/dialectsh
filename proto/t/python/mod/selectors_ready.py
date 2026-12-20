# SPDX-License-Identifier: MIT
import os, selectors
r, w = os.pipe()
with selectors.DefaultSelector() as s:
    key = s.register(w, selectors.EVENT_WRITE, False)
    print(s.select(0) == [(key, selectors.EVENT_WRITE)])
    print(s.unregister(w).data)
os.close(r)
os.close(w)
