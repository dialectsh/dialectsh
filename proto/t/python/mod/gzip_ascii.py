# SPDX-License-Identifier: MIT
import gzip, io
with io.FileIO('/dev/null') as f:
    print(f.read())
with gzip.open(io.BytesIO(gzip.compress(b'hello')), 'rt', encoding='ascii') as f:
    print(f.read())
