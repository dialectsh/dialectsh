# SPDX-License-Identifier: MIT
import unittest

case = unittest.TestCase()
for flag in ([], [1]):
    case.longMessage = flag
    print(case._formatMessage('custom', 'default'), repr(case._formatMessage('', 'default')))
