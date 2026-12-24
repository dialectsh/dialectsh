# SPDX-License-Identifier: MIT
# Text operands of protocol 0: a bad one is refused, never replaced by the bytes that follow it.
import io
import pickle

rows = [
    b"(lp0\n(lp1]ag1\nag1\na..", b"c__builtin__\ncomplex\np0\n(F1.0\nF2.0\ntpV\nRp2\n..",
    b"I1\x95\n.", b"I010\n.", b"I0x10\n.", b"I 5 \n.", b"I08\n.", b"I5L\n.", b"I01\n.", b"I99999999999999999999\n.",
    b"L010L\n.", b"L-7L\n.", b"L1\x95L\n.", b"LL\n.", b"F1\x95\n.", b"F1_0.0\n.", b"F-inf\n.", b"F1e400\n.", b"F\n.",
    b"I7\np0x10\n.", b"I7\np1e3\n.", b"I7\np 3\n0g3\n.", b"I7\np-1\n.", b"I7\np\n.", b"I7\np1\x95\n.",
    b"I7\np99999999999999999999\n.", b"gx\n.", b"g-1\n.", b"g1\x95\n.", b"g99999999999999999999\n.",
    b"V\xe9\\u00e9\n.", b"V\\\\u0041\n.", b"V\\u12\n.", b"V\\U00110000\n.", b"V\\UFFFFFFFF\n.", b"V\\ud800\n.", b"V\\\n.",
    b"(i\x95\nx\n.", b"c\x95\nx\n.", b"\x8b\xff\xff\xff\xff.",
]


def attempt(load, row):
    try:
        return ascii(load(row))
    except Exception as e:
        return type(e).__name__


for row in rows:
    print(row, attempt(pickle.loads, row), attempt(lambda raw: pickle._Unpickler(io.BytesIO(raw)).load(), row))
