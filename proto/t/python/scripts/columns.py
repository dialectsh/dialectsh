# SPDX-License-Identifier: MIT
for name, price in [("tea", 3.5), ("coffee", 1234.125)]:
    print("{:.<10} {:>10,.2f}".format(name, price))
