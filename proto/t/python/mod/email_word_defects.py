# SPDX-License-Identifier: MIT
from email._encoded_words import decode

for enc in ('unknown-8bit', 'unknown-charset', 'us-ascii'):
    text, charset, lang, errors = decode('=?' + enc + '?q?=FE?=')
    print(ascii(text), charset, [type(x).__name__ for x in errors])
