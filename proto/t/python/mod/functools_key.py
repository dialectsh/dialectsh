# SPDX-License-Identifier: MIT
import functools
key = functools.cmp_to_key(mycmp=lambda x, y: y-x)
print(key.obj, key(obj=3).obj, key(4) < key(1))
for call in (lambda: key(), lambda: key(3) > 2, lambda: hash(key(1))):
    try:
        call()
    except TypeError:
        print('invalid')
