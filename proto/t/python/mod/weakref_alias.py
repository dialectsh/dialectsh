# SPDX-License-Identifier: MIT
import typing, weakref

for obj in (list[str], typing.Dict[str, int], typing.Union[int, str]):
    print(weakref.ref(obj)() is obj)
try:
    weakref.ref(int | str)
except TypeError:
    print("union")
