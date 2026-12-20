# SPDX-License-Identifier: MIT
import warnings
from urllib import parse

print(parse.unwrap(' <URL:https://host/> '))
print(parse._splituser('a@b@host'), parse._splitnport('host:008'))
print(parse._splitattr('/a;x;y'), parse._splitvalue('x=a=b'))
with warnings.catch_warnings(record=True) as seen:
    warnings.simplefilter('always')
    print(parse.splitquery('a?b?c'))
    print(seen[0].category.__name__)
