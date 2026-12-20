# SPDX-License-Identifier: MIT
import unicodedata as u

for text in ["ascii", "bücher", "例子", "한국", "aééß", "à\u0316", "𝄞", "עברית"]:
    encoded = text.encode("punycode")
    assert encoded.decode("punycode") == text
    print(encoded, u.category(text[0]), u.bidirectional(text[0]))
    decomposed = u.normalize("NFD", text)
    print(decomposed, u.normalize("NFC", decomposed))
print(u.combining("\u0301"), u.name("é"), u.name("\0", None))
try:
    b"!".decode("punycode")
except UnicodeError:
    print("invalid")
