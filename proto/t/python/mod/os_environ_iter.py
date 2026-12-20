# SPDX-License-Identifier: MIT
import os
os.environ['DSH_ITER_TEST'] = 'one'
keys = iter(os.environ)
next(keys)
os.environ['DSH_ITER_ADDED'] = 'two'
print('DSH_ITER_ADDED' in keys)
