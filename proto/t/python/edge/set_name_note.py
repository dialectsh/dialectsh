# SPDX-License-Identifier: MIT
class D:
    def __set_name__(self, owner, name): raise ValueError("bad")

try:
    class C: x = D()
except Exception as e:
    print(type(e).__name__, type(e.__cause__).__name__)
    print(e.__notes__)
