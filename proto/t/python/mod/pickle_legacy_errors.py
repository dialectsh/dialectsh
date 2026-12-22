# SPDX-License-Identifier: MIT
import pickle
from _compat_pickle import NAME_MAPPING, REVERSE_NAME_MAPPING

for name in ("Exception", "OSError", "KeyError"):
    print(NAME_MAPPING["exceptions", name])
for exc in (FileNotFoundError, ModuleNotFoundError, ValueError):
    print(REVERSE_NAME_MAPPING["builtins", exc.__name__])
    print(pickle.loads(pickle.dumps(exc, protocol=2)).__name__)
