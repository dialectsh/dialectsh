# SPDX-License-Identifier: MIT
import builtins

for cls in (PythonFinalizationError, builtins._IncompleteInputError):
    print(cls.__name__, cls.__base__.__name__, str(cls("test")))
