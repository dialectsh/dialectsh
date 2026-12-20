# SPDX-License-Identifier: MIT
from pprint import pprint, pformat, PrettyPrinter
d = {'z': [1,2,3], 'a': {'y':2,'x':3}}
print(pformat(d))
pprint(d, indent=2, width=12)
pprint(d, width=20, sort_dicts=False)
print(PrettyPrinter(width=12).pformat(('a', 'bbb', [1, 2])))
pprint('one two three four five', width=12)
