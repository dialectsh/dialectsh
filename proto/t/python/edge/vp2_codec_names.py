# SPDX-License-Identifier: MIT
import codecs
import sys

sys.modules["unicodedata"] = None
try:
    b"\\N{NULL}".decode("unicode_escape")
except UnicodeError as exc:
    print(exc)
del sys.modules["unicodedata"]
decoder = codecs.getincrementaldecoder("unicode_escape")()
for fragment in (br"abc\N", br"{LATIN SMALL ", br"LETTER A}\N{NULL}"):
    print(repr(decoder.decode(fragment)))
for raw in (br"\N{BAD}", br"\N{}", br"\N{TAB}", br"\N{KEYCAP NUMBER SIGN}"):
    print(repr(raw.decode("unicode_escape", "replace")))
for text in ("hi", "α☀", "\0\ud800", "字"):
    error = UnicodeEncodeError("ascii", text, 0, len(text), "example")
    print(codecs.namereplace_errors(error))
