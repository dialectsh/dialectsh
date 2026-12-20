# SPDX-License-Identifier: MIT
for n in [-101, 101, 10**30]:
    for d in [-7, 7]:
        print(divmod(n, d), n // d, n % d)
