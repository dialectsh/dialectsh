# SPDX-License-Identifier: MIT
import os, tempfile
with tempfile.TemporaryDirectory() as d:
    p = d + '/link'
    print(os.path.lexists(p))
    os.symlink('missing', p)
    print(os.path.lexists(p), os.path.exists(p))
