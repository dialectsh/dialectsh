# SPDX-License-Identifier: MIT
import inspect

enabled = False
def make(prefix):
    def describe(item):
        return prefix, enabled, len(item.enabled), missing
    return describe

fn = make("tag")
refs = inspect.getclosurevars(fn)
print(refs.nonlocals, refs.globals, sorted(refs.builtins), sorted(refs.unbound))
scope = {}
exec("def read(): return key, len", scope)
scope["__builtins__"] = {"key": None}
refs = inspect.getclosurevars(scope["read"])
print(refs.builtins, sorted(refs.unbound))
try:
    inspect.getclosurevars(len)
except TypeError:
    print("builtin")
