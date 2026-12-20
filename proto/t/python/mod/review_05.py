# SPDX-License-Identifier: MIT
import os, tempfile
before = os.getcwd()
with tempfile.TemporaryDirectory() as work:
    os.chdir(work)
    import os,shutil
    with open('a','w') as f: f.write('new')
    os.symlink('a','link')
    with open('b','w') as f: f.write('old')
    try: shutil.copyfile('link','b',follow_symlinks=0)
    except Exception as e: print(type(e).__name__)
    print(open('b').read())
    os.chdir(before)
