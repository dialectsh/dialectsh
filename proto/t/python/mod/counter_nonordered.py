# SPDX-License-Identifier: MIT
from collections import Counter
print(Counter(a=None, b=1))
try:
    Counter.fromkeys(['a', 'b'])
except NotImplementedError:
    print('undefined')
