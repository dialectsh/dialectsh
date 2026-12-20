# SPDX-License-Identifier: MIT
for n in range(0, 100, 17):
    x = (1 << n) - 1
    print(x.bit_count(), x.bit_length(), pow(x, 3, 17))
