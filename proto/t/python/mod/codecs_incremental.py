# SPDX-License-Identifier: MIT
import codecs
import io

for name in ("utf-8", "utf-8-sig", "utf-16", "utf-16-be", "utf-32", "utf-32-le",
             "cp1250", "cp1252", "ascii", "latin-1", "unicode_escape"):
    info = codecs.lookup(name)
    encode, decode, reader, writer = info
    text = "aé€😀"
    data = encode(text, "replace")[0]
    encoder = info.incrementalencoder(errors="replace")
    chunks = [bytes([x]) for x in data]
    d = info.incrementaldecoder()
    first = d.decode(data[:3])
    state = d.getstate()
    d.reset()
    d.setstate(state)
    print(info.name, len(info), encoder.getstate(), state, first + d.decode(data[3:], final=True))
    print(b"".join(codecs.iterencode(text, name, "replace")) == data,
          "".join(codecs.iterdecode(chunks, name)) == decode(data)[0])
    f = io.TextIOWrapper(io.BytesIO(data), encoding=name)
    print(f.read(1), f.read(1), f.read())

for name in ("utf-8", "utf-16", "utf-32"):
    d = codecs.getincrementaldecoder(name)()
    try:
        d.decode("😀".encode(name)[:-1], True)
    except UnicodeDecodeError as exc:
        print(type(exc).__name__)
    f = io.TextIOWrapper(io.BytesIO(("a" * 8190 + "😀b").encode(name)), encoding=name)
    print(len(f.read(8189)), f.read(2), f.read())

class Pair(codecs.BufferedIncrementalDecoder):
    def _buffer_decode(self, data, errors, final):
        n = len(data) if final else len(data) // 2 * 2
        return data[:n].decode(), n

class Prefix(codecs.BufferedIncrementalEncoder):
    def _buffer_encode(self, text, errors, final):
        n = len(text) if final else max(0, len(text)-1)
        return text[:n].encode(), n

for obj, fn, part in [(Pair(), "decode", b"xyz"), (Prefix(), "encode", "aéb")]:
    call = getattr(obj, fn)
    print(call(part), obj.getstate(), call(part, True))

for name in ("utf-16", "utf-32"):
    mark = codecs.BOM_UTF16_BE if name == "utf-16" else codecs.BOM_UTF32_BE
    payload = mark + "🌿z".encode(name + "-be")
    decoder = codecs.getincrementaldecoder(name)()
    print(decoder.decode(payload[:1]), decoder.getstate())
    print(decoder.decode(payload[1:-1]), decoder.getstate())
    print(decoder.decode(payload[-1:], True))
    decoder.reset()
    try:
        decoder.decode("x".encode(name + "-le"))
    except UnicodeDecodeError as exc:
        print(exc.encoding, exc.start, exc.end)

for name in ("idna", "punycode"):
    print(list(codecs.iterencode(["www.ex", "ample.org"], name)))

for name in ("cp1250", "cp1252"):
    raw = bytes(range(128, 256))
    text = raw.decode(name, "replace")
    print(text.encode(name, "replace").hex())

for errors in ("ignore", "replace"):
    print(list(codecs.iterdecode([b"a\xe2", b"b\xc3"], "utf8", errors)))
