# SPDX-License-Identifier: MIT
import codecs
for enc in ['UTF8','latin-1','ascii','utf-16','utf-32','utf-16-be']:
    b=codecs.encode('aé😀',enc,'replace')
    print(codecs.lookup(enc).name,b.hex(),codecs.decode(b,enc))
import tempfile, os
with tempfile.TemporaryDirectory() as d:
    name=os.path.join(d,'file')
    with codecs.open(name,'w','utf-16') as f:
        f.write('é')
        f.write('x')
    with codecs.open(name,'r','utf-16') as f:
        print(f.read())
