# SPDX-License-Identifier: MIT
import os
class Bad:
    def __fspath__(self):
        return 2
for path in (3, Bad()):
    try:
        os.fspath(path)
    except TypeError as e:
        print(e)
