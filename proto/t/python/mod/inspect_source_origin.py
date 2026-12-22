# SPDX-License-Identifier: MIT
import inspect

class Parent:
    pass

Generated = type("Generated", (Parent,), {})
try:
    inspect.getsource(Generated)
except OSError:
    print("no definition")
try:
    1 / 0
except ZeroDivisionError as exc:
    print(inspect.getsource(exc.__traceback__).startswith("# SPDX"))
