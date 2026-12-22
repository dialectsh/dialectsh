# SPDX-License-Identifier: MIT
# object.__dir__ through super(), and sys switch interval accessors.
import sys
class C:
    def __dir__(self):
        return super().__dir__() + ["extra"]
c = C()
c.field = 1
names = dir(c)
print("extra" in names, "field" in names, "__init__" in names, names == sorted(names))
print(type(object.__dir__(c)).__name__, sorted(object.__dir__(c)) == sorted(set(object.__dir__(c))))
old = sys.getswitchinterval()
sys.setswitchinterval(1e-6)
print(sys.getswitchinterval() == 1e-6)
sys.setswitchinterval(old)
for bad in (0, -1, "x"):
    try:
        sys.setswitchinterval(bad)
    except (ValueError, TypeError) as exc:
        print(type(exc).__name__)
