# SPDX-License-Identifier: MIT
import codecs

for s in ("+ and ~", "clé-π!", "😎+/€", "A\\B", "a\x00b", "é+/"):
    raw = s.encode("utf7")
    print(raw, raw.decode("utf-7") == s)
    for i in range(len(raw) + 1):
        dec = codecs.getincrementaldecoder("utf7")()
        assert dec.decode(raw[:i]) + dec.decode(raw[i:], True) == s
for data in (b"+A-", b"+AAB-", b"+x", b"+?", b"\xff"):
    print(ascii(data.decode("utf-7", "replace")))
print(codecs.utf_7_encode("ž"))
print(codecs.utf_7_decode(b"z+AAA"))
print(ascii(b"+2AA\xff".decode("utf7", "replace")))
import inspect
print(inspect.signature(codecs.utf_7_encode), inspect.signature(codecs.utf_7_decode))
