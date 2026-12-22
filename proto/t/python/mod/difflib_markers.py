# SPDX-License-Identifier: MIT
from difflib import _mdiff
print(list(_mdiff(['a', 'b', 'c'], ['a', 'd', 'c'], 0)))
print(list(_mdiff(['abc 1\n'], ['abc 2\n'])))
print(list(_mdiff([], ['extra\n'])))
