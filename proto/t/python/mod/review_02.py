# SPDX-License-Identifier: MIT
import os, tempfile
before = os.getcwd()
with tempfile.TemporaryDirectory() as work:
    os.chdir(work)
    import os,subprocess as s
    with open('f','w') as f: f.write('abcd')
    with open('f','a+b') as f:
        f.seek(0)
        s.run(['/usr/bin/printf','X'],stdout=f)
    print(open('f').read())
    os.chdir(before)
