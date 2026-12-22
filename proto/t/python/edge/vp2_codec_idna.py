# SPDX-License-Identifier: MIT
import codecs

for text in ("", "MAIL.Example", "faß.de", "BÜCHER。Example.", "παράδειγμα.gr", "K", "e\u0301", "ا١ا", "北.京", "a\u200cb"):
    raw = text.encode("idna")
    print(raw, raw.decode("idna"))
for text in (".", "a..b", "abcא", "a"*64, "\u200d"):
    try:
        text.encode("idna")
    except UnicodeEncodeError as exc:
        print(exc.start, exc.end, exc.reason)
d = codecs.getincrementaldecoder("idna")()
print(d.decode(b"xn--bch"), d.decode(b"er-kva.de", True))
