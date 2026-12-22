# SPDX-License-Identifier: MIT
import sys
import unittest

print(sys.flags.bytes_warning)
for a, b in ((None, []), (1, 1), ([], 2)):
    try:
        unittest.TestCase().assertSequenceEqual(a, b)
    except AssertionError as exc:
        print(exc)
