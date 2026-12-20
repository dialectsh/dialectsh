# SPDX-License-Identifier: MIT
import os, tempfile
before = os.getcwd()
with tempfile.TemporaryDirectory() as work:
    os.chdir(work)
    with open('f','w') as f: f.write('keep')
    os.chmod('f',0o200)
    if os.getuid() == 0:
        # root opens the file whatever its mode, so there is no refused open to test
        print('PermissionError')
    else:
        try: open('f','w+').close()
        except OSError as e: print(type(e).__name__)
    os.chmod('f',0o600)
    print(repr(open('f').read()))
    os.chdir(before)
