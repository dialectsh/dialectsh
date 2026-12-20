# SPDX-License-Identifier: MIT
import os, tempfile
before = os.getcwd()
with tempfile.TemporaryDirectory() as work:
    os.chdir(work)
    import os,sys
    os.makedirs('real/sub')
    os.symlink('real/sub','alias')
    with open('sample.py','w') as f: f.write('x=1')
    with open('real/sample.py','w') as f: f.write('x=2')
    sys.path.insert(0,'alias/..')
    import sample
    print(sample.x)
    os.chdir(before)
