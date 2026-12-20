# SPDX-License-Identifier: MIT
import inspect
import types

code = (lambda: 1).__code__
d = vars(types.CodeType)
print(type(d).__name__, d["co_name"].__get__(code))
for cls in (types.MethodType, types.NoneType, types.FrameType, types.TracebackType):
    print(inspect.signature(cls), cls.__text_signature__)
try:
    inspect.signature(types.CellType)
except ValueError:
    print('optional group')
import typing
import weakref
for cls in (typing.TypeVar, weakref.ref):
    try:
        inspect.signature(cls)
    except ValueError:
        print(cls.__text_signature__)
