# SPDX-License-Identifier: MIT
import difflib as d
print(d.IS_LINE_JUNK(' # '), d.IS_CHARACTER_JUNK('\t'))
print(list(d.Differ().compare(['a'], ['a'])))
print(list(d.diff_bytes(d.unified_diff, [], [b'\xff'])))
print(sorted(d.SequenceMatcher(None, '', 'a'*201).bpopular))
