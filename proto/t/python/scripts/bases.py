# SPDX-License-Identifier: MIT
for text in ["0x_fF", "-0o77", "0b1_010"]:
    n = int(text, 0)
    print(n, bin(n), oct(n), hex(n))
