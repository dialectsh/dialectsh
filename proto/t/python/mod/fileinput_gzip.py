# SPDX-License-Identifier: MIT
import fileinput, gzip, tempfile, os
with tempfile.TemporaryDirectory() as d:
    name = os.path.join(d, "text.gz")
    with gzip.open(name, 'wb') as f:
        f.write(b'hello\n')
    with fileinput.FileInput(name, openhook=fileinput.hook_compressed, encoding='utf-8') as src:
        print(list(src))
