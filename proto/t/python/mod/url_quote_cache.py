# SPDX-License-Identifier: MIT
import warnings
import urllib.parse as u
print(u.quote.__module__, u.SplitResult.__module__, len(u.__all__))
with warnings.catch_warnings(record=True) as seen:
    warnings.simplefilter('always')
    q = u.Quoter(b'/')
    print(q[65], q[47], q[32], seen[0].category.__name__)
u.clear_cache()
print(u.quote('x&y'))
for query in ('abc', [['k', 'v']], [('k',)]):
    try:
        u.urlencode(query)
    except (ValueError, TypeError) as e:
        print(type(e).__name__)
