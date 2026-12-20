# SPDX-License-Identifier: MIT
import linecache
name = "<generated>"
linecache.cache[name] = (2, None, ["a\n"], name)
print(repr(linecache.getline(name, 1)))
linecache.clearcache()
print(linecache.getlines(name))
