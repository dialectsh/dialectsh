# SPDX-License-Identifier: MIT
import unittest
t = unittest.TestCase()
with t.assertRaisesRegex(expected_exception=ValueError, expected_regex="bad"):
    raise ValueError("bad input")
print(t.assertRaisesRegex(TypeError, None, len, 2))
