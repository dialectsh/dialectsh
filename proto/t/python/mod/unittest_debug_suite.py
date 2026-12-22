# SPDX-License-Identifier: MIT
import unittest

class Case(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        print('setup')
        cls.addClassCleanup(print, 'cleanup')

    @classmethod
    def tearDownClass(cls):
        print('teardown')

    def test_run(self):
        print('test')

    @unittest.skip
    def test_skip(self):
        print('unreachable')

unittest.TestSuite([Case('test_run')]).debug()
try:
    Case('test_skip').debug()
except unittest.SkipTest as e:
    print('skip', repr(str(e)))
