# SPDX-License-Identifier: MIT
import os, shutil, tempfile
from unittest.mock import patch
with tempfile.TemporaryDirectory() as root:
    src, dst = [os.path.join(root, x) for x in ('a', 'b')]
    os.mkdir(src)
    with patch.object(os, 'chmod', side_effect=PermissionError('metadata')):
        try:
            shutil.copytree(src, dst)
        except shutil.Error as exc:
            print(exc.args[0][0][2])
