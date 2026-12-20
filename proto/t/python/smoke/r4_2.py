# SPDX-License-Identifier: MIT
import fileinput
with fileinput.input("original", inplace=True) as lines:
    for line in lines: print(line.upper(), end="")
print(repr(open("original").read()))
