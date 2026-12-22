# SPDX-License-Identifier: MIT
import inspect, linecache

for obj in (int, abs):
    try:
        inspect.getfile(obj)
    except TypeError as exc:
        print(exc)
name = "<generated>"
co = compile("pass", name, "exec")
print(inspect.getsourcefile(co))
linecache.cache[name] = (5, None, ["pass\n"], name)
print(inspect.getsourcefile(co))
