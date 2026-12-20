# SPDX-License-Identifier: MIT
import inspect

class Reader:
    def __get__(self, obj, owner):
        return 42

class Removable(Reader):
    def __delete__(self, obj):
        pass

for obj in (Reader(), Removable(), property(), int.__add__, Reader.__get__, Reader):
    print(inspect.isdatadescriptor(obj), inspect.ismethoddescriptor(obj), inspect.isroutine(obj))
