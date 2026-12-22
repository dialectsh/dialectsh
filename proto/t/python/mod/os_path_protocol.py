# SPDX-License-Identifier: MIT
import os
class Name:
    def __fspath__(self):
        return 'path'
class Disabled(Name):
    __fspath__ = None
print(isinstance(Name(), os.PathLike), issubclass(Disabled, os.PathLike))
try:
    os.fspath(Disabled())
except TypeError as exc:
    print(exc)
try:
    os.rename(Disabled(), "ignored")
except TypeError as exc:
    print(exc)
