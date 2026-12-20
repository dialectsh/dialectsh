# SPDX-License-Identifier: MIT
import traceback

class Outer:
    class Problem(Exception):
        pass

for module in ('__main__', 'example.sub'):
    Outer.Problem.__module__ = module
    print(traceback.format_exception(Outer.Problem('message'))[-1].strip())
print(traceback.format_exception(ValueError('message'))[-1].strip())
