# SPDX-License-Identifier: MIT
import difflib as d
s = d.SequenceMatcher(None, "abcd", "abxd")
print(s.get_matching_blocks(), s.find_longest_match())
print(s.get_opcodes(), s.ratio(), s.quick_ratio(), s.real_quick_ratio())
print(d.get_close_matches("cat", ["bat", "cats", "cat", "dog"]))
a, b = ["abcde\n", "z\n"], ["abxde\n", "z\n", "end\n"]
for f in (d.unified_diff, d.context_diff, d.ndiff):
    print(list(f(a, b)))
