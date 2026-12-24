# SPDX-License-Identifier: MIT
import os, shutil, tempfile
with tempfile.TemporaryDirectory() as d:
    os.mkdir(d+'/src')
    with open(d+'/src/file', 'wb') as f:
        f.write(b'contents')
    for fmt in ('zip','tar','gztar','bztar','xztar'):
        archive = shutil.make_archive(d+'/backup',fmt,d+'/src')
        shutil.unpack_archive(archive,d+'/'+fmt)
        with open(d+'/'+fmt+'/file','rb') as f:
            print(fmt, f.read())
    print(shutil.make_archive(d+'/dry','zip',dry_run=True).endswith('.zip'), os.path.exists(d+'/dry.zip'))
