# SPDX-License-Identifier: MIT
import os, tempfile
before = os.getcwd()
with tempfile.TemporaryDirectory() as work:
    os.chdir(work)
    with open('f','wb') as f: f.write(b'\xffa')
    with open('f',errors='ignore') as f: print(repr(f.read(1)))
    os.chdir(before)
