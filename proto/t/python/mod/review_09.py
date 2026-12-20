# SPDX-License-Identifier: MIT
import os, tempfile
before = os.getcwd()
with tempfile.TemporaryDirectory() as work:
    os.chdir(work)
    import os,subprocess as s
    with open('out','w') as f:
        s.run(['/bin/sh','-c','echo err >&2'],stdout=f,stderr=1)
    print(repr(open('out').read()))
    os.chdir(before)
