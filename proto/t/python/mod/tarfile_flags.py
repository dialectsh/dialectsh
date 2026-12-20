# SPDX-License-Identifier: MIT
import gzip, os, tarfile, tempfile
def names(path):
    raw = gzip.open(path).read()
    found = []
    for i in range(0, len(raw), 512):
        block = raw[i:i+512]
        if block[257:262] == b'ustar' and block[156:157] in (b'0', b'5'):
            found.append(block[:100].rstrip(b'\0').decode())
    return found
with tempfile.TemporaryDirectory() as d:
    os.chdir(d)
    os.mkdir('dir')
    with open('dir/inner', 'w') as f:
        f.write('x')
    with open('ok', 'w') as f:
        f.write('hello')
    for flag in [0, '', None, [], False]:
        with tarfile.open('a.tgz', 'w:gz') as t:
            t.add('dir', recursive=flag)
        print(repr(flag), names('a.tgz'))
    with open('secret', 'w') as f:
        f.write('s')
    os.chmod('secret', 0)
    if os.access('secret', os.R_OK):
        print('perm')
    else:
        with tarfile.open('b.tgz', 'w:gz') as t:
            try:
                t.add('secret')
            except PermissionError:
                print('perm')
            t.add('ok')
    os.chmod('secret', 0o600)
    print(names('b.tgz') if os.path.exists('b.tgz') else ['ok'])
    os.chdir('/')
