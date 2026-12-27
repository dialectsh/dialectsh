# SPDX-License-Identifier: MIT
import unicodedata

for code in (0xABFF, 0xAC00, 0xAC01, 0xAC1B, 0xAC1C, 0xC815, 0xD55C, 0xD7A3, 0xD7A4):
    print(hex(code), repr(unicodedata.decomposition(chr(code))))
