# SPDX-License-Identifier: MIT
"""Case mappings, cased context and Python's Unicode string predicates."""


for text in (
    "", "0123", "_", "if", "_x9", "2x", "À9", "東京", " ", "ᚁ", "\x00", "\x1c",
    "\t\u00a0\u3000", " \u200b", "\u202f", "\u00ad", "\ufeff", "\ue000", "\u0378",
    "٢９", "²", "⅓", "四", "ⅷ", "💡", "𝔸", "𐐨", "A\u0301", "\u0301", "x·z",
    "ǅ", "Ⅻb", "Ab-Cd", "AB-C", "ǅǅ", "ß", "ᵃ", "\u0345", "Ⓐ", "Ａbc", "x³",
    chr(0xd800), chr(0x10ffff), chr(0x2ebf0), chr(0x1c89),
):
    print(repr(text), text.isascii(), text.isidentifier(), text.isprintable(),
          text.isalpha(), text.isalnum(), text.isspace(),
          text.isdecimal(), text.isdigit(), text.isnumeric(),
          text.islower(), text.isupper(), text.istitle())

for text in (
    "", "aBc d'EF", "3rd PLACE", "ǆǅǄ", "ßtraße ẞ", "İıiI", "ﬃﬄ", "ὈΔΥΣΣΕΎΣ",
    "Σ", "ΣΣΣ", "ΑΣΑ ΑΣ", "Α'Σ.Α", "ΆΣ́", "Α\u0345Σ", "\u0345Σ", "AΣ\u0345B",
    "ᾀΣ", "a\u0301bc", "ძაღლი", "Ꭰꭰ", "𐐀𐐨", "A\x00B", "a" + chr(0xdfff) + "Σ",
):
    print(repr(text), [text.lower(), text.upper(), text.casefold(),
                       text.capitalize(), text.title(), text.swapcase()])

spaces = "\x1c\x85\u00a0\u2004\u205f\u3000"
print((spaces + "abc" + spaces).strip(), ("a" + spaces + "b").split())
for method in ("abc".lower, "abc".title, "abc".isalpha, "abc".isspace):
    try:
        method("x")
    except TypeError:
        print("extra argument")
    try:
        method(x=1)
    except TypeError:
        print("keyword")
