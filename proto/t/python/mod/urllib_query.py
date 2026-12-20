# SPDX-License-Identifier: MIT
import urllib.parse
print(urllib.parse.quote('a/b ?é+', safe=''))
print(urllib.parse.urlencode({'page': 3, 'a b': 'c/d'}))
