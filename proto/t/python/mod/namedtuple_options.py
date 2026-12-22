# SPDX-License-Identifier: MIT
from collections import namedtuple
Record = namedtuple(typename='Record', field_names='class id id', rename=1)
print(Record.__slots__, Record.__doc__)
for args, kw in [(('class', 'x'), {}), (('T', 'x', True), {}), (('T', 'x'), {'defaults': False})]:
    try:
        namedtuple(*args, **kw)
    except (ValueError, TypeError) as exc:
        print(type(exc).__name__)
