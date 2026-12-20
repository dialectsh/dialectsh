# SPDX-License-Identifier: MIT
from difflib import HtmlDiff
s = HtmlDiff().make_file(['a'], ['a','<new>'])
print('<table' in s, '&lt;new&gt;' in s, 'diff_add' in s)
HtmlDiff._default_prefix = 0
print(HtmlDiff._default_prefix)
