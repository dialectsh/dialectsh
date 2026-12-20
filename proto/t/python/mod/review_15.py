# SPDX-License-Identifier: MIT
import os, tempfile
before = os.getcwd()
with tempfile.TemporaryDirectory() as work:
    os.chdir(work)
    try:
        with tempfile.TemporaryDirectory(dir='.') as d:
            os.mkdir(d+'/x')
            open(d+'/x/file','w').close()
            os.chmod(d+'/x',0o500)
    except OSError as e: print(type(e).__name__)
    print(os.path.exists(d))
    with tempfile.TemporaryDirectory(dir=".") as d:
        os.mkdir(d+"/locked")
        open(d+"/locked/file","w").close()
        os.chmod(d+"/locked",0)
    print(os.path.exists(d))
    os.chdir(before)
