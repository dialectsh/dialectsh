# SPDX-License-Identifier: MIT
import sys
import types


class Spec:
    @property
    def _initializing(self):
        sys.modules[name] = replacement
        return False


name = "cache_example"
replacement = types.ModuleType(name)
for fromlist in [(), ("entry",)]:
    module = types.ModuleType(name)
    module.__spec__ = Spec()
    sys.modules[name] = module
    try:
        print(__import__(name, fromlist=fromlist) is replacement)
    finally:
        del sys.modules[name]

import _imp

print(_imp.is_frozen(name), name in _imp._frozen_module_names())
try:
    _imp.is_frozen_package(name)
except ImportError as exc:
    print(exc)
