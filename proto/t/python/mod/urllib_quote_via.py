# SPDX-License-Identifier: MIT
from urllib.parse import quote, urlencode

print(urlencode({'q': 'a b/é'}, safe='/', encoding='latin-1', quote_via=quote))
print(urlencode([(b'key', b'\xff')]))
