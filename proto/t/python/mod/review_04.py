# SPDX-License-Identifier: MIT
import os, tempfile
before = os.getcwd()
with tempfile.TemporaryDirectory() as work:
    os.chdir(work)
    with tempfile.TemporaryDirectory(delete=0,dir='.') as d:
        open(d+'/keep','w').close()
    print(os.path.exists(d+'/keep'))
    with tempfile.NamedTemporaryFile(delete=0) as f:
        name = f.name
    print(os.path.exists(name))
    os.unlink(name)
    with tempfile.NamedTemporaryFile(delete_on_close=0) as f:
        f.close()
        print(os.path.exists(f.name))
    print(os.path.exists(f.name))
    os.chdir(before)
