# SPDX-License-Identifier: MIT
for line in "a\tb\r\n\tend\n".splitlines(True):
    print(repr(line.expandtabs(4)))
