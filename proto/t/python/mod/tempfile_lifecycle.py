# SPDX-License-Identifier: MIT
import os, tempfile as t
from pathlib import Path
with t.TemporaryDirectory(prefix="prefix") as root:
    print(Path(root).parent == Path(t.gettempdir()), Path(root).name.startswith("prefix"))
    print(Path(t.mkdtemp(dir=root)).is_dir())
    fd, path = t.mkstemp(suffix=".txt", dir=root)
    print(os.write(fd, b"abc"), path.endswith(".txt"))
    os.close(fd)
    print(Path(path).read_bytes(), os.stat(path).st_mode & 0o777)
    with t.NamedTemporaryFile(mode="w+", dir=root) as f:
        print(f.write("test"), Path(f.name).exists())
        f.seek(0)
        print(f.read())
    print(Path(f.name).exists())
    with t.TemporaryFile() as f:
        print(f.mode, f.write(b"abc"), f.seek(0), f.read())
    with t.SpooledTemporaryFile(max_size=3) as f:
        print(f.write(b"abc"), f._rolled)
        print(f.write(b"d"), f._rolled, f.seek(0), f.read())
print(Path(root).exists())
