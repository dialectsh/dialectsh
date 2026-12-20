# SPDX-License-Identifier: MIT
from email import _encoded_words as words

print(words.encode_q(b'hi _?='))
print(words.encode_b(b'abc!'))
print(words.encode('hi there', lang='en'))
print(words.encode('áéí'))
