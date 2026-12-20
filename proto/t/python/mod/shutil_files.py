# SPDX-License-Identifier: MIT
import shutil as s, os, io
from pathlib import Path
base = Path("copy_test_" + str(os.getpid()))
src = base / "src"
src.mkdir(parents=True)
try:
    f = src / "a"
    f.write_bytes(b"abc")
    f.chmod(0o640)
    print(s.copyfile(f, src / "b").read_bytes())
    print(s.copy(f, src / "c").stat().st_mode & 0o777)
    print(s.copy2(f, src / "d").stat().st_mtime_ns == f.stat().st_mtime_ns)
    tree = s.copytree(src, base / "out")
    print(sorted(p.name for p in tree.iterdir()))
    print(s.move(tree / "a", base / "moved").read_bytes())
    print(s.which("a", path=str(src)), s.which("sh", path="/bin"))
    usage = s.disk_usage(base)
    print(usage.total > 0, usage._fields)
    os.environ["COLUMNS"] = "94"
    os.environ["LINES"] = "33"
    print(s.get_terminal_size())
    stream = io.BytesIO()
    s.copyfileobj(io.BytesIO(b"12345"), stream, 2)
    print(stream.getvalue())
finally:
    s.rmtree(base)
print(base.exists())
skip = s.ignore_patterns("*.log", "tmp*")
print(sorted(skip("/x", ["a.log", "b.txt", "tmp1", "c.py"])))
