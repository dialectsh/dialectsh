# SPDX-License-Identifier: MIT
import unittest, warnings
case = unittest.TestCase()
case.assertFalse([])
case.assertTrue([0])
case.assertIs(None, None)
case.assertIsNot(0, False)
case.assertIsNone(None)
case.assertIsNotNone(0)
case.assertNotEqual(False, 1)
case.assertNotIn(2, [1])
case.assertIsInstance(1, int)
case.assertNotIsInstance(1, str)
case.assertNotRegex("abc", "xyz")
case.assertLess(0, 1)
case.assertLessEqual(1, 1)
case.assertGreater(2, 1)
case.assertAlmostEqual(1, 1.00001, places=4)
case.assertNotAlmostEqual(1, 2)
case.assertSequenceEqual([1], (1,))
case.assertSetEqual({1}, {1})
case.assertListEqual([], [])
case.assertTupleEqual((), ())
case.assertRaisesRegex(ValueError, "invalid", int, "bad")
case.assertWarnsRegex(UserWarning, "hello", warnings.warn, "hello")
with case.assertRaises((ValueError, KeyError)) as cm:
    raise KeyError("test")
print(cm.exception)
for test, args in [(case.assertTrue, ([],)), (case.assertEqual, (1, 2)),
                   (case.assertRaises, (ValueError,)), (case.assertIn, (1, []))]:
    try:
        if test == case.assertRaises:
            with case.assertRaises(ValueError):
                pass
        else:
            test(*args)
    except AssertionError as e:
        print(e)
for fn, x, y in [(case.assertSetEqual, {1}, {2}),
                 (case.assertDictEqual, {"a": 1}, {"a": 2})]:
    with case.assertRaises(AssertionError) as diff:
        fn(x, y)
    print(diff.exception)
print(case.id())
