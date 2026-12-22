# SPDX-License-Identifier: MIT
import tempfile
with tempfile.NamedTemporaryFile() as raw:
    raw.write(b'\xff')
    raw.flush()
    with open(raw.name, encoding='ascii') as f:
        try:
            f.readline()
        except UnicodeDecodeError:
            print(repr(f.readline()))
