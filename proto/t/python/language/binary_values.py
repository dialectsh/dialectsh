# SPDX-License-Identifier: MIT
"""Binary literals, immutable snapshots, subclass storage and key equivalence."""

raw = b'' B"hi\377\xfe" b'''\0
''' rb"\x41" Br'\0'
print(raw, b"'\t\r\n\\", b'"\'', f"{raw!r}", list(raw))
print(bytes(), bytearray(), bool(bytes()), bytes(3), bytearray(True))
print(bytes(source=[0, 255]), bytearray(i * i for i in range(6)))
print(bytes(raw) is raw, raw[:] is raw, raw == bytearray(raw), raw == str(raw))
print(tuple(reversed(raw)), raw[-1], raw[-2::-2], raw[1:5:2], raw[:1 << 100])
print(b'a' + bytearray(b'b'), bytearray(b'b') + b'a', raw * 0, 2 * b'xy')
print(ord(b'\xff'), ord(bytearray([0])), int(b'101', 2), int(bytearray(b'15')), float(b'1.5'))
print(255 in raw, b'hi' in raw, bytearray(b'i\xff') in raw, b'' in b'')
print(b'\x80' > b'\x7f', bytearray(b'abc') < b'abd', b'' <= bytearray())


class Blob(bytes):
    pass


class Mutable(bytearray):
    pass


class Index:
    def __index__(self):
        return 2


class Both(Index):
    def __bytes__(self):
        return b'custom'


print(bytes(Index()), bytes([Index()]), bytes(Both()), bytearray(Both()))
k = Blob(b'foo')
other = bytes([102, 111, 111])
print(type(k) is Blob, isinstance(k, bytes), k[:], k + Mutable(b'!'))
print(hash(k) == hash(other), k == other, len({k, other, b'foo', 'foo'}))
d = {k: 1, 'foo': 2, other: 3}
print(d, d[b'foo'], d['foo'], next(iter(d)) is k)
for x in (b'a', Mutable(b'b'), k, b'c'):
    match x:
        case [v]:
            print('sequence', v)
        case b'a':
            print('literal')
        case bytearray(v):
            print('mutable', v)
        case bytes(v):
            print('bytes', v)
match d:
    case {b'foo': a, 'foo': b}:
        print(a, b)

for action in (lambda: bytes("x"), lambda: bytes(-1), lambda: bytes(1 << 100),
               lambda: bytes([1, 256]), lambda: bytearray([-1]), lambda: bytes([1.2]),
               lambda: b"ab"[2], lambda: raw[1 << 100], lambda: raw[::0],
               lambda: hash(bytearray()), lambda: {Mutable()}, lambda: {bytearray(): 0},
               lambda: b'a' < 'b', lambda: 'a' in b'abc', lambda: b'a' in 'abc',
               lambda: 256 in b'', lambda: b'a' + 'b', lambda: sum([], b'')):
    try:
        print(action())
    except (TypeError, ValueError, IndexError, OverflowError) as exc:
        print(type(exc).__name__)
