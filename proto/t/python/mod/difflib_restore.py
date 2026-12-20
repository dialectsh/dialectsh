# SPDX-License-Identifier: MIT
import difflib as d

delta = ['  a', '- b', '? ^', '+ c']
print(list(d.restore(delta, 1)), list(d.restore(delta, 2)))
print(d._format_range_context(1, 4), d._format_range_unified(1, 4))
