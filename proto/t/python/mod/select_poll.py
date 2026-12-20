# SPDX-License-Identifier: MIT
import os, select
r, w = os.pipe()
p = select.poll()
p.register(r, select.POLLIN)
print(p.poll(0))
os.write(w, b'x')
print(p.poll(0) == [(r, select.POLLIN)])
p.unregister(r)
os.close(r)
os.close(w)
