# SPDX-License-Identifier: MIT
import os, tempfile
before = os.getcwd()
with tempfile.TemporaryDirectory() as work:
    os.chdir(work)
    n=len(os.listdir('/proc/self/fd'))
    t=tempfile.TemporaryDirectory(delete=False,dir='.')
    with t as path: os.rmdir(path)
    print(len(os.listdir('/proc/self/fd'))-n)
    t = tempfile.TemporaryDirectory(delete=False, dir='.')
    with t as path:
        open(path+'/file', 'w').close()
    t.cleanup()
    print(os.path.exists(path))
    os.chdir(before)
