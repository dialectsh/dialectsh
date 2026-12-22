# SPDX-License-Identifier: MIT
import inspect
import pickle

for fn in (abs, len, isinstance, inspect.isclass, inspect.isfunction):
    print(fn.__module__, fn.__name__, pickle.loads(pickle.dumps(fn)) is fn)
