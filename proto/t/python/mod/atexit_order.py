# SPDX-License-Identifier: MIT
import atexit
atexit.register(print, 'end', 2, sep='-')
@atexit.register
def bye():
    print('bye')
def skip(): print('wrong')
atexit.register(skip)
atexit.unregister(skip)
print('start')
