# SPDX-License-Identifier: MIT
from difflib import SequenceMatcher
s = SequenceMatcher(None, 'one', 'tone')
ops, blocks = s.get_opcodes(), s.get_matching_blocks()
print(ops is s.get_opcodes(), blocks is s.get_matching_blocks())
s.set_seq2('two')
print(ops is s.get_opcodes(), blocks is s.get_matching_blocks())
