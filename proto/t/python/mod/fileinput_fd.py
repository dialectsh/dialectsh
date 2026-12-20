# SPDX-License-Identifier: MIT
import fileinput
with fileinput.input([__file__]) as f:
    print(f.fileno())
    next(f)
    print(fileinput.fileno() >= 0)
    f.nextfile()
    print(f.fileno())
