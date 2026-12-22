# SPDX-License-Identifier: MIT
from collections import ChainMap, Counter, OrderedDict, defaultdict, deque
from types import MappingProxyType
from pprint import pformat
d = {'z': 1, 'a': 2}
for item in (ChainMap(d, d), Counter('xbbccc'), OrderedDict(d),
             defaultdict(int, d), deque(d, maxlen=4), MappingProxyType(d)):
    print(pformat(item, width=12))
