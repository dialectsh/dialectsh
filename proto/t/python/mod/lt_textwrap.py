# SPDX-License-Identifier: MIT
from textwrap import TextWrapper
w = TextWrapper(width=18, fix_sentence_endings=True)
print(w._split("well-known--now"))
print(w.wrap("Hi. Another test."))
