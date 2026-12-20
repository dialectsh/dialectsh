# SPDX-License-Identifier: MIT
import inspect
class Factory:
    def __new__(cls, key=1): return object.__new__(cls)
s = inspect.signature(Factory)
print(s, s.bind(2) == s.bind(key=2), s.bind(2) == s.bind(3))
