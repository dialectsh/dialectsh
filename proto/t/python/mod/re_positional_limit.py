# SPDX-License-Identifier: MIT
import re
import warnings

with warnings.catch_warnings(record=True) as seen:
    warnings.simplefilter('always')
    print(re.sub('a', 'b', 'aa', 1), re.split('a', 'aaa', 1))
    print(re.subn('a', 'b', 'aa', count=1))
    print([str(w.message) for w in seen])
