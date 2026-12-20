# SPDX-License-Identifier: MIT
import os, select
r, w = os.pipe()
print(select.select([r], [w], [], 0) == ([], [w], []))
print(os.write(w, b'ok'), select.select([r], [], [], 0)[0] == [r])
print(os.read(r, 2))
os.close(r)
os.close(w)
