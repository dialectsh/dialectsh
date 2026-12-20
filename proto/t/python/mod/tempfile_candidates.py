# SPDX-License-Identifier: MIT
import os, tempfile
print(os.getcwd() in tempfile._candidate_tempdir_list())
with tempfile.TemporaryDirectory() as d:
    p = tempfile.mktemp(prefix="new", suffix=".bin", dir=d)
    print(os.path.basename(p).startswith("new"), p.endswith(".bin"), os.path.exists(p))
    original = tempfile._get_candidate_names
    try:
        tempfile._get_candidate_names = lambda: iter(["first", "second"])
        for i in range(2):
            print(os.path.basename(tempfile.mkdtemp(dir=d)))
    finally:
        tempfile._get_candidate_names = original
