# SPDX-License-Identifier: MIT
import binascii as b
s = b"\0ab\xff"
print(b.crc_hqx(s, 42))
u = b.b2a_uu(s, backtick=True)
print(u, b.a2b_uu(u))
q = b.b2a_qp(b"_ a=\t\n", header=True)
print(q, b.a2b_qp(q, header=True))
