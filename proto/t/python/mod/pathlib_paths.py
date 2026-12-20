# SPDX-License-Identifier: MIT
from pathlib import Path, PurePath, PurePosixPath
import os
for p in map(PurePath, [".", "/", "//a//./b", "foo/.env", "foo/a..tar.gz", "../a."]):
    print(repr(p), p.parts, p.anchor, p.name, p.stem, p.suffix, p.suffixes, p.parent, list(p.parents))
p = PurePosixPath("/foo") / "bar.txt"
print(p.with_name("x"), p.with_suffix(".c"), p.with_stem("b"), p.joinpath("a", "b"))
print(p.relative_to("/foo"), p.is_relative_to("/"), p.relative_to("/a", walk_up=True))
print(p.match("*.txt"), p.full_match("*.txt"), p.full_match("**/*.txt"))
print("a" / Path("b"), Path.cwd() == Path(".").absolute(), os.fspath(p))
root = Path("path_test_" + str(os.getpid()))
sub = root / "sub"
sub.mkdir(parents=True)
f = sub / "a.txt"
link = root / "link"
try:
    sub.mkdir(exist_ok=True)
    f.touch()
    print(f.write_text("hé\n", encoding="utf8"), f.read_text().strip())
    print(f.write_bytes(b"abc"), f.read_bytes(), f.stat().st_size)
    try:
        f.write_bytes("bad")
    except TypeError:
        print(f.read_bytes())
    with f.open() as stream:
        print(stream.read())
    f.chmod(0o600)
    link.symlink_to("sub/a.txt")
    print(link.is_symlink(), link.readlink(), link.samefile(f), link.resolve() == f.absolute())
    print(sorted(x.name for x in root.iterdir()), [x.name for x in root.rglob("*.txt")])
    for d, dirs, files in root.walk():
        print(d.relative_to(root), dirs, files)
    f = f.rename(sub / "b").replace(sub / "c")
    print(f.is_file(), sub.is_dir(), link.exists(), f.name)
finally:
    link.unlink(missing_ok=True)
    f.unlink(missing_ok=True)
    sub.rmdir()
    root.rmdir()
    f.unlink(missing_ok=True)
