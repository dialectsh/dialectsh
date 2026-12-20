# SPDX-License-Identifier: MIT
import os
import tempfile

with tempfile.TemporaryDirectory() as directory:
    previous = os.getcwd()
    os.chdir(directory)
    try:
        import os, zipfile
        z = zipfile.ZipFile('out', 'w')
        z.writestr('x', 'data')
        if os.path.exists('out'):
            os.rename('out', 'saved')
        with open('out', 'wb') as f:
            f.write(b'keep')
        z.close()
        print(open('out', 'rb').read(4), os.path.exists('saved'))
    finally:
        os.chdir(previous)
