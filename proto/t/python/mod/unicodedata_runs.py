# SPDX-License-Identifier: MIT
# Long runs of combining characters: their canonical order keeps the characters of one class as they came.
import unicodedata
from zlib import crc32

marks = [0x300, 0x301, 0x316, 0x317, 0x327, 0x328, 0x345, 0x334, 0x5b0, 0x64b, 0x3099, 0x1d165]
bases = [97, 0xe9, 0x1ea5, 0xac00, 0x1100, 0x1161, 0x11a8, 0x212b, 0x958, 0xfb2c, 0x304b]
x = 7
for length in (1, 2, 3, 5, 9, 40, 700):
    text = []
    for i in range(3 * length):
        x = (x * 1103515245 + 12345) % 2147483648
        pool = bases if i % length == 0 else marks
        text.append(chr(pool[(x >> 8) % len(pool)]))
    text = "".join(text)
    for form in ("NFC", "NFD", "NFKC", "NFKD"):
        out = unicodedata.normalize(form, text)
        print(length, form, len(out), "%08x" % crc32(out.encode()), ascii(out[:6]), unicodedata.is_normalized(form, out))
