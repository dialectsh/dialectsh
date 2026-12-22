# SPDX-License-Identifier: MIT
import os, tempfile, unittest

class Loader(unittest.TestLoader):
    def _find_tests(self, start_dir, pattern):
        print(self._get_name_from_path(os.path.join(start_dir, "pkg", "a.py")), pattern)
        return []

with tempfile.TemporaryDirectory() as root:
    loader = Loader()
    print(loader.discover(root, "case*.py").countTestCases())
    print(loader._top_level_dir)
