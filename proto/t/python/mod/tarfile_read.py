# SPDX-License-Identifier: MIT
import tarfile, tempfile, os
with tempfile.TemporaryDirectory() as d:
    os.mkdir(d+'/src')
    with open(d+'/src/a','wb') as f:
        f.write(b'abc')
    for mode in ('w', 'w:gz'):
        with tarfile.open(d+'/out', mode) as t:
            t.add(d+'/src', 'sub')
        with tarfile.open(d+'/out') as t:
            print(t.getnames(), t.extractfile('sub/a').read())
print(len(tarfile.TarInfo('file').tobuf()))
