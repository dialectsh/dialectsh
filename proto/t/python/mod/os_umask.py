# SPDX-License-Identifier: MIT
import os
import inspect

class Mask:
    def __index__(self):
        return 0o027

old = os.umask(Mask())
try:
    for value in (None, 2**32):
        try:
            os.umask(value)
        except (TypeError, OverflowError) as exc:
            print(type(exc).__name__)
    print(oct(os.umask(0o077)))
finally:
    print(oct(os.umask(old)))
print(inspect.signature(os.umask))
