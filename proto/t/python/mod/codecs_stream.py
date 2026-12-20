# SPDX-License-Identifier: MIT
import codecs
import io

for name in ("utf-8", "utf-16", "cp1250"):
    buf = io.BytesIO()
    w = codecs.getwriter(name)(buf)
    w.write("é")
    w.writelines(["a\r\n", "á\n", "b"])
    buf.seek(0)
    r = codecs.getreader(name)(buf)
    print(r.read(1), repr(r.readline()), list(r))
    r.seek(0)
    print(r.readlines(keepends=False))
    r.seek(0)
    print(repr(r.read(chars=2)), repr(r.read()))

buf = io.BytesIO()
rec = codecs.EncodedFile(buf, "utf-8", "latin1")
rec.write("été".encode())
print(buf.getvalue())
rec.seek(0)
print(rec.read())

def search(key):
    print("search", key)
    if key == "my_utf":
        return codecs.CodecInfo(name=key, encode=codecs.getencoder("utf8"),
                                decode=codecs.getdecoder("utf8"))

codecs.register(search)
info = codecs.lookup("My UTF")
print(isinstance(info, tuple), info.name, codecs.lookup("my-utf") is info)
print("é".encode("my_utf").decode("my_utf"))
codecs.unregister(search)
try:
    codecs.lookup("my_utf")
except LookupError:
    print("unregistered")

from encodings.cp1250 import IncrementalDecoder
print(IncrementalDecoder is codecs.getincrementaldecoder("windows-1250"))
print(IncrementalDecoder().decode(b"\x9a\x9d"))
