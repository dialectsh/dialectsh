# SPDX-License-Identifier: MIT
import inspect
import linecache

path = "<example>"
text = "\ndef double(x):\n    return x * 2"
ns = {}
exec(compile(text, path, "exec"), ns)
func = ns["double"]
try:
    inspect.findsource(func)
except OSError:
    print("uncached")
linecache.cache[path] = (len(text), None, text.splitlines(True), path)
print(inspect.findsource(func))
print(repr(inspect.getsource(func)))

import tempfile
with tempfile.NamedTemporaryFile() as empty:
    print(linecache.getlines(empty.name))
