# SPDX-License-Identifier: MIT
from urllib.parse import urlencode
print(urlencode(dict(a=['a b',2],b=[],c=False), doseq=[1]))
print(urlencode([('x', ('/', b'abc'))], True, '/'))
