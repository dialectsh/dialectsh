# SPDX-License-Identifier: MIT
import fileinput, tempfile, os
with tempfile.TemporaryDirectory() as d:
    p=os.path.join(d,'a')
    with open(p,'w') as f: f.write('ab\ncd\n')
    with fileinput.input(p,inplace=[1],backup='.old') as lines:
        for line in lines: print(line.upper(),end='')
    for line in fileinput.input([p,p+'.old'],inplace=[]):
        print(os.path.basename(fileinput.filename()),fileinput.lineno(),fileinput.isfirstline(),line.strip())
