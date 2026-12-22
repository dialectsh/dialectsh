# SPDX-License-Identifier: MIT
import unicodedata as u

for db in (u, u.ucd_3_2_0):
    print(db.unidata_version)
    for ch in "⑴ﬃÅ³５⅓☃—稀😀\udfff":
        print(db.east_asian_width(ch), db.mirrored(ch), db.decomposition(ch),
              db.decimal(ch, None), db.digit(ch, None), db.numeric(ch, None),
              db.category(ch), db.bidirectional(ch), db.name(ch, None))
    for label in ("KEYCAP DIGIT ONE", "BOM", "GREEK SMALL LETTER PI"):
        try:
            print(db.lookup(label))
        except KeyError:
            print("missing")
    for form in ("NFC", "NFKC", "NFD", "NFKD"):
        text = "aﬃ①\u0301\u212b\U0002f868"
        result = db.normalize(form, text)
        print(result, db.is_normalized(form, result), db.is_normalized(form, text))
