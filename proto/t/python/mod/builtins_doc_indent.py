# SPDX-License-Identifier: MIT
class C:
    """  title
        one
          two
    """

def f():
    "\n\tword\n    end\n"

print(repr(C.__doc__), repr(f.__doc__))
