# SPDX-License-Identifier: MIT
import shutil
import tempfile

with tempfile.NamedTemporaryFile() as f:
    try:
        shutil.make_archive('unused', 'zip', root_dir=f.name, dry_run=True)
    except NotADirectoryError as exc:
        print(exc.errno, exc.filename == f.name)
