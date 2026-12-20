# SPDX-License-Identifier: MIT
print(sorted({s.strip().lower() for s in "A,a, B,,C".split(",") if s}))
