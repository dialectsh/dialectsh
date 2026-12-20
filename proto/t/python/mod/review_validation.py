# SPDX-License-Identifier: MIT
import argparse, os, subprocess, tempfile
from pathlib import Path

with tempfile.TemporaryDirectory() as d:
    p = Path(d) / 'data'
    for action in [
        lambda: p.write_text('lost', encoding=False),
        lambda: p.write_text('lost', errors=False),
        lambda: argparse.FileType('w', bufsize='bad')(str(p)),
        lambda: subprocess.run(['/usr/bin/touch', str(p)], bufsize='bad'),
        lambda: subprocess.run(["/usr/bin/touch", str(p)], args=["/bin/true"]),
        lambda: tempfile.NamedTemporaryFile(mode=False, dir=d),
        lambda: os.popen('true', buffering='bad').close(),
    ]:
        if p.exists():
            p.unlink()
        try:
            action()
        except Exception as e:
            print(type(e).__name__)
        print(p.exists())
    p.touch()
    q = Path(d) / 'link'
    q.symlink_to(p)
    print(q.is_file(follow_symlinks=0), q.stat(follow_symlinks=0).st_ino == p.stat().st_ino)
    try:
        q.chmod(0o400, follow_symlinks=0)
    except NotImplementedError:
        print('no follow')
