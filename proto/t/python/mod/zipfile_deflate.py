# SPDX-License-Identifier: MIT
import zipfile, tempfile
with tempfile.TemporaryDirectory() as d:
    name = d+'/sample.zip'
    with zipfile.ZipFile(name,'w',zipfile.ZIP_DEFLATED) as z:
        z.writestr('folder/a', 'abc')
        z.writestr('b',b'x',zipfile.ZIP_STORED)
    print(zipfile.is_zipfile(name))
    with zipfile.ZipFile(name) as z:
        print(z.namelist(), z.read('folder/a'))
        z.extractall(d)
    with open(d+'/b','rb') as f:
        print(f.read())
