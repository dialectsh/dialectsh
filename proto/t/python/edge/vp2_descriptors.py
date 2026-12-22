# SPDX-License-Identifier: MIT
import re
import types

for key in ("__eq__", "__ne__", "__lt__", "__hash__", "__bool__"):
    descriptor = vars(type(None))[key]
    print(isinstance(descriptor, types.WrapperDescriptorType))
    print(type(getattr(None, key)) is types.MethodWrapperType)
print(hash(None), None.__eq__(0), None.__ne__(None))
for cls in (types.GetSetDescriptorType, types.MemberDescriptorType,
            types.ClassMethodDescriptorType, types.MethodDescriptorType,
            types.WrapperDescriptorType, types.MethodWrapperType, re.Match):
    try:
        cls()
    except TypeError:
        print(cls.__name__)
    else:
        raise AssertionError
print(type(tuple.__new__).__name__, type(tuple.mro).__name__, type(type.mro).__name__)

from collections.abc import Hashable
class Buffer(bytearray):
    def __repr__(self):
        return "custom"
class Key(bytes):
    __hash__ = None
print(str(Buffer(b"text")), repr(Buffer(b"text")))
print(isinstance(Key(b"k"), Hashable))
print(hash(int | str) == hash(frozenset((int, str))))
