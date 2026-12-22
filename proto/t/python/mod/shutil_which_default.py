# SPDX-License-Identifier: MIT
import os, shutil
from unittest.mock import patch
with patch.dict(os.environ):
    os.environ.pop('PATH', None)
    with patch.object(os, 'confstr', return_value='/bin', create=True):
        print(shutil.which('sh'), shutil.which(b'sh'))
