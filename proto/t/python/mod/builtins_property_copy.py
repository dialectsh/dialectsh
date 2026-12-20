# SPDX-License-Identifier: MIT
p = property(int, str, bool)
print(p.getter(None).fget is int, p.setter(None).fset is str, p.deleter(None).fdel is bool)
