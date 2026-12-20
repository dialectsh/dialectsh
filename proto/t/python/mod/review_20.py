# SPDX-License-Identifier: MIT
import os, tempfile
before = os.getcwd()
with tempfile.TemporaryDirectory() as work:
    os.chdir(work)
    import os,shutil
    os.mkdir('a')
    os.symlink('missing','a/link')
    try: shutil.copytree('a','b')
    except Exception as e: print(type(e).__name__)
    os.chdir(before)
