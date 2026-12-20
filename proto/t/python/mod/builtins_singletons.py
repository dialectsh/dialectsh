# SPDX-License-Identifier: MIT
for value in (None, ..., NotImplemented):
    cls = type(value)
    print(cls() is value, cls.__new__(cls) is value, value.__repr__())
    if value is not None:
        print(cls.__reduce__(value))
