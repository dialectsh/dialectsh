# SPDX-License-Identifier: MIT
import os, warnings
old = os.getcwd
try:
    os.getcwd = lambda: "/tmp/example"
    print(os.path.abspath("child"), os.path.relpath("child", "/tmp"))
finally:
    os.getcwd = old
with warnings.catch_warnings(record=True) as seen:
    warnings.simplefilter("always")
    os.path.exists(False)
    print(seen[0].category.__name__)
