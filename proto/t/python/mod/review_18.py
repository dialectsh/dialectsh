# SPDX-License-Identifier: MIT
import os, tempfile
before = os.getcwd()
with tempfile.TemporaryDirectory() as work:
    os.chdir(work)
    from pathlib import Path
    p=Path('link')
    p.symlink_to('target')
    try: p.touch()
    except OSError as e: print(type(e).__name__)
    print(Path('target').exists())
    os.chdir(before)
