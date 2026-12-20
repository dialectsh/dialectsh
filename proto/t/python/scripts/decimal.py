# SPDX-License-Identifier: MIT
for s in [" 1_000.25 ", "+1e-2", "-0.0"]:
    x = float(s)
    print(x, x.as_integer_ratio())
