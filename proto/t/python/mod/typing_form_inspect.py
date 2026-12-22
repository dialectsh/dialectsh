# SPDX-License-Identifier: MIT
import typing, inspect

print(isinstance(typing.Union, type), isinstance(typing.ClassVar, type))
for cls in typing.ParamSpec, typing.TypeVar, typing.TypeVarTuple:
    print(inspect.signature(cls.__mro_entries__))
