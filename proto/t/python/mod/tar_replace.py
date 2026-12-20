# SPDX-License-Identifier: MIT
import tarfile
m = tarfile.TarInfo('old')
m.pax_headers['a'] = 'one'
n = m.replace(name='new', uid=None)
n.pax_headers['a'] = 'two'
print(n.name, n.uid, m.name, m.uid, m.pax_headers)
print(m.replace(deep=[]).pax_headers is m.pax_headers)
try:
    m.replace(size=1)
except TypeError:
    print('invalid')
