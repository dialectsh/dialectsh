# SPDX-License-Identifier: MIT
import difflib
h = difflib.HtmlDiff()
page = h.make_file(['é\n'], ['é'], charset='us-ascii')
print('content="text/html; charset=us-ascii"' in page, '&#233;' in page)
print('class="diff_chg"' in h.make_table(['a\n\n'], ['a']))
