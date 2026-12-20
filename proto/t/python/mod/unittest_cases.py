# SPDX-License-Identifier: MIT
import io, re, unittest, warnings

class Cases(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        print("start")
    @classmethod
    def tearDownClass(cls):
        print("end")
    def setUp(self):
        self.addCleanup(print, "cleanup")
    def tearDown(self):
        print("down")
    def test_good(self):
        self.assertAlmostEqual(1, 1.01, delta=.1)
        self.assertCountEqual([[1], [2]], [[2], [1]])
        self.assertDictEqual({}, {})
        self.assertRegex("abc", "b")
        self.assertIn("b", "abc")
        self.assertGreaterEqual(2, 2)
        self.assertRaises(ValueError, int, "x")
        with self.assertRaisesRegex(ValueError, "invalid") as cm:
            int("abc")
        print(type(cm.exception).__name__)
        with self.assertWarns(UserWarning) as w:
            warnings.warn("hello")
        print(w.warning)
        with self.assertRaises(AssertionError) as d:
            self.assertMultiLineEqual("a\nb\n", "a\nc\n")
        print(str(d.exception))
    @unittest.skipIf([0], "later")
    def test_skip(self):
        self.fail()
    @unittest.expectedFailure
    def test_x(self):
        self.fail("oops")

for verbosity in (1, 2):
    stream = io.StringIO()
    tests = unittest.defaultTestLoader.loadTestsFromTestCase(Cases)
    r = unittest.TextTestRunner(stream=stream, verbosity=verbosity).run(tests)
    print(re.sub(r"in [0-9.]+s", "in Xs", stream.getvalue()))
    print(r.testsRun, r.wasSuccessful(), len(r.errors), len(r.expectedFailures))

class Bad(unittest.TestCase):
    def test_sub(self):
        for i in range(3):
            with self.subTest(i=i):
                self.assertTrue(i)
    def test_error(self):
        raise ValueError()
r = unittest.TestResult()
unittest.TestSuite([Bad("test_sub"), Bad("test_error")]).run(r)
print(r.testsRun, r.wasSuccessful(), len(r.failures), len(r.errors))
print(r.failures[0][0].id())
