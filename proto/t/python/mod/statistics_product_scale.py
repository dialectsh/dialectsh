# SPDX-License-Identifier: MIT
import sys, statistics
for x in (sys.float_info.max, sys.float_info.min, 5e-324):
    print(statistics._sqrtprod(x, x) == x)
