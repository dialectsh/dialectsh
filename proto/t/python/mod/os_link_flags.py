# SPDX-License-Identifier: MIT
import os, tempfile
with tempfile.TemporaryDirectory() as root:
    link = root + '/link'
    os.symlink('.', link, target_is_directory=True)
    print(os.readlink(link))
    try:
        os.chmod(link, 0o700, follow_symlinks=False)
    except NotImplementedError:
        print('unsupported')
