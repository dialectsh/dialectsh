# SPDX-License-Identifier: MIT
from collections import UserList, UserDict, UserString
from pprint import pformat

for obj in (UserList([10, 20, 30]), UserDict(b=2, a=1), UserString("one two three")):
    print(pformat(obj, width=9))
