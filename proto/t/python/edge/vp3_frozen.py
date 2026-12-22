# SPDX-License-Identifier: MIT
import __hello__ as hello
import importlib

print(hello is importlib.import_module("__hello__"), hello.initialized, hello.__spec__.origin)
for n in (1, 2, 4):
    cls = getattr(hello, f"TestFrozenUtf8_{n}")
    print(cls.__module__, cls.__name__, cls.__doc__)
print(hello.main())
