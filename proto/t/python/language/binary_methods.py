# SPDX-License-Identifier: MIT
"""Byte offsets, ASCII transformations and binary formatting."""

for make in (bytes, bytearray):
    value = make(b' \tA\xffB AB\n')
    print(value.find(255), value.find(b'B', 5), value.rfind(b'B', -50, 8))
    print(value.index(b'AB'), value.rindex(66), value.count(b''), value.count(b'', 100))
    print(value.startswith((b'x', bytearray(b'A')), 2), value.endswith(b'AB', None, -1))
    print(value.strip(), value.lstrip(b' \tA'), value.rstrip(b'\nB'))
    print(value.removeprefix(b' \t'), value.removesuffix(b'B\n'))
    print(value.lower(), value.upper(), value.title(), value.swapcase(), value.capitalize())
    print(value.isascii(), value.isalpha(), value.isalnum(), value.isupper(), value.istitle())
    print(value.split(), value.rsplit(None, 1), value.split(sep=b'B', maxsplit=1))
    print(value.partition(bytearray(b'B')), value.rpartition(b'B'), value.partition(b'none'))
    print(value.replace(b'A', b'a', 1), value.replace(b'', b'_', 3))
    print(value.center(12, b'.'), value.rjust(10), value.ljust(11), value.expandtabs(3))
    print(make(b'-7').zfill(4), make(b'123').isdigit(), make(b'\r\f').isspace())
    print(make(b'a\r\nb\x0bc\r').splitlines(keepends=True))
    print(make(b'|').join((v for v in [b'\x00', value, bytearray()])))
    table = make.maketrans(b'AB', b'xy')
    print(type(table), value.translate(table, delete=b' '), value.translate(None, b'\t'))
    print(value.hex(), value.hex("-", 2), value.hex(sep=b':', bytes_per_sep=-2))
    print(make.fromhex(" 00 \tFF 4142"), make.fromhex(value.hex()) == value)
    print(make(b"%% %s %b %c %5c %.2b") % (value, b'\xff', 0, bytearray(b'A'), b'xyz'))
    print(make(b"%a %r %#06x %03d %.*f") % ("ß", value, -15, 7, 2, 1.25))
    print(make(b"%(value)b") % {b"value": value})


class Binary:
    def __bytes__(self):
        return b'hello'


print(b"%s:%b" % (Binary(), Binary()))
for action in (lambda: b'x'.split(b''), lambda: b'x'.index(1),
               lambda: b'x'.join([b'', '']), lambda: b'x'.replace('x', b'y'),
               lambda: b'x'.hex('ß'), lambda: bytes.fromhex("A B"),
               lambda: bytearray.fromhex("z0"), lambda: b'%s' % "text",
               lambda: b'%c' % 256, lambda: b'%c' % b'AB', lambda: b'none' % 7):
    try:
        action()
    except Exception as exc:
        print(type(exc).__name__)
