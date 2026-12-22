# SPDX-License-Identifier: MIT
import inspect

class C:
    # First line
    # Second line
    def f(self):
        pass

print(repr(inspect.getcomments(C.f)))
print(inspect.getcomments(len), inspect.getcomments(C))
