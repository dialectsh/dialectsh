# SPDX-License-Identifier: MIT
"""Encoding error boundaries, surrogate round trips and integer byte order."""

text = 'A\x00č🐍'
print(text.encode(), bytes(text, 'utf8'), bytearray(text, encoding='UTF_8'))
print(text.encode().decode(), str(text.encode(), encoding='utf-8'))
print('é'.encode('latin-1'), bytes([128, 255]).decode('iso-8859-1'))
for mode in ('ignore', 'replace', 'backslashreplace'):
    print(text.encode('ascii', errors=mode))
    print(bytearray(b'A\x80\xffB').decode('ascii', mode))
    for raw in (b'\xe2\x82', b'\xed\xa0\x80', b'X\xe2\x82A', b'\xc0\x80', b'\xf4\x90\x80\x80'):
        print(raw.decode(errors=mode))
raw = b'A\x80\xff\xc3\xa9'
escaped = raw.decode(errors='surrogateescape')
print(repr(escaped), escaped.encode(errors='surrogateescape') == raw)
print(repr('\ud800'.encode(errors='surrogatepass').decode(errors='surrogatepass')))
for action in (lambda: b'ab\xff'.decode(), lambda: b'A\xf0\x9f'.decode(),
               lambda: b'X\xe2\x82A'.decode(), lambda: text.encode('ascii'),
               lambda: '\ud800'.encode(), lambda: b'\xff'.decode('ascii')):
    try:
        action()
    except UnicodeError as exc:
        print(type(exc).__name__, exc.encoding, exc.start, exc.end, exc.reason, repr(exc.object))
        print(str(exc))

for n in (0, 128, -128, -129, 2 ** 100 + 5, -(2 ** 110)):
    for order in ('big', 'little'):
        raw = n.to_bytes(16, order, signed=True)
        print(raw, int.from_bytes(raw, order, signed=True))
print((0).to_bytes(0), (65).to_bytes(), int.from_bytes(bytes=[1, 2]))
print(int.from_bytes(bytearray(b'\xff'), signed=True), bool.from_bytes(b''), bool.from_bytes(b'abc'))
for action in (lambda: (256).to_bytes(), lambda: (128).to_bytes(1, signed=True),
               lambda: (-1).to_bytes(), lambda: (1).to_bytes(-1),
               lambda: int.from_bytes(0), lambda: int.from_bytes(b'', 'native'),
               lambda: b'fee'.decode("unknown-codec"), lambda: b'\xff'.decode(errors='unknown'),
               lambda: 'x'.encode(None), lambda: str('hi', 'ascii')):
    try:
        action()
    except Exception as exc:
        print(type(exc).__name__)
