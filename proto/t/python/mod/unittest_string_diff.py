# SPDX-License-Identifier: MIT
import unittest
t = unittest.TestCase()
for a,b in [('red','blue'), ('','word'), ('x','x\n')]:
    try:
        t.assertEqual(a,b)
    except AssertionError as e:
        print(repr(str(e)))
t.maxDiff = 2
print(t._truncateMessage('small', 'été'))
t._diffThreshold = 0
try:
    t.assertEqual('ø'*100 + '1', 'ø'*100 + '2')
except AssertionError as e:
    print(e)
try:
    t.assertSequenceEqual([1], [3])
except AssertionError as e:
    print('Diff is' in str(e))
