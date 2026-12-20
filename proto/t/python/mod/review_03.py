# SPDX-License-Identifier: MIT
import os, tempfile
before = os.getcwd()
with tempfile.TemporaryDirectory() as work:
    os.chdir(work)
    with open('f','w') as f: f.write('abcd')
    with open('f','r+') as f:
        f.read(1)
        f.truncate()
    print(open('f').read())
    with open("f","r+") as f:
        f.read(1)
        f.write("X")
    print(open("f").read())
    os.chdir(before)
