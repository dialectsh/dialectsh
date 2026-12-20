# SPDX-License-Identifier: MIT
import os, tempfile
before = os.getcwd()
with tempfile.TemporaryDirectory() as work:
    os.chdir(work)
    with open('f','w') as f: f.write('keep')
    os.chmod('f',0o200)
    with open('f','a') as f:
        try: print(f.truncate(6))
        except OSError as e: print(type(e).__name__)
    os.chdir(before)
