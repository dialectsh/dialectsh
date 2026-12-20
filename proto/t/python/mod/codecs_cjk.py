# SPDX-License-Identifier: MIT
import codecs
import io

cases = [
    ("sjis", "日本語ｶﾅ", b"\x82 "),
    ("cp932", "髙①ｱ", b"\x81 "),
    ("euc_jp", "日本語ｱ丂", b"\x8f\xa1"),
    ("iso2022_jp", "¥‾日本語", b"\xff"),
    ("gb2312", "中文测试", b"\xa1 "),
    ("gbk", "漢字镕", b"\x81 "),
    ("gb18030", "中文€😀\U0010ffff", b"\x810\x81"),
    ("big5", "繁體中文", b"\xa4 "),
    ("cp950", "繁體中文€", b"\xa4 "),
    ("euc_kr", "한국어갂", b"\xa4\xd4\xa4"),
    ("cp949", "한국어갂", b"\x81 "),
    ("johab", "한국어갂", b"\x84 "),
]
for name, text, bad in cases:
    info = codecs.lookup(name)
    data = text.encode(name)
    print(info.name, data.hex(), data.decode(name))
    print(b"".join(codecs.iterencode(text, name)) == data)
    decoder = info.incrementaldecoder()
    parts = []
    for byte in data:
        parts.append(decoder.decode(bytes([byte])))
        state = decoder.getstate()
        decoder.reset()
        decoder.setstate(state)
    print("".join(parts) + decoder.decode(b"", True), decoder.getstate())
    print(info.streamreader(io.BytesIO(data)).read())
    for errors in ["strict", "replace", "ignore", "backslashreplace", "xmlcharrefreplace", "surrogateescape"]:
        try:
            print(errors, ascii((b"a" + bad).decode(name, errors)))
        except UnicodeDecodeError as exc:
            print(exc.encoding, exc.start, exc.end, exc.reason)
        except TypeError:
            print("TypeError")
        try:
            print(("a\udcff" if name == "gb18030" else "a😀").encode(name, errors))
        except UnicodeEncodeError as exc:
            print(exc.encoding, exc.start, exc.end, exc.reason)
    print(bad.decode(name, "surrogateescape").encode(name, "surrogateescape") == bad)
    print(ascii(info.streamreader(io.BytesIO(bad), "replace").read()))

for name, raw in [("iso2022_jp", b"\x1b$X"), ("iso2022_jp", b"\x1b$B!!\x1b("),
                  ("gb18030", b"\x810\xff0"), ("euc_jp", b"\x8f\xff\xff")]:
    print(raw.decode(name, "backslashreplace"))
