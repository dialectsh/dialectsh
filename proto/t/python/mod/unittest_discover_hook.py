# SPDX-License-Identifier: MIT
import os
import tempfile
import unittest

class Loader(unittest.TestLoader):
    def _get_module_from_name(self, name):
        print(name)
        raise unittest.SkipTest("optional")

with tempfile.TemporaryDirectory() as root:
    os.mkdir(os.path.join(root, "pkg"))
    for name in ("test_one.py", "pkg/__init__.py", "pkg/test_inner.py"):
        open(os.path.join(root, name), "w").close()
    result = Loader().discover(root).run(unittest.TestResult())
    print(result.testsRun, len(result.skipped))
    import pickle
    suite = unittest.TestSuite([unittest.TestSuite()])
    print(type(pickle.loads(pickle.dumps(suite))).__module__)
