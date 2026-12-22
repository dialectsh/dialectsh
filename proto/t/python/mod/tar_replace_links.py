# SPDX-License-Identifier: MIT
# Links, FIFOs and copies extracted over names that are taken: what replaces the old entry, and what keeps it.
import io, os, stat, tarfile, tempfile


def archive(*members):
    buf = io.BytesIO()
    with tarfile.open(fileobj=buf, mode="w") as tar:
        for name, kind, value in members:
            info = tarfile.TarInfo(name)
            if kind == tarfile.REGTYPE:
                info.size = len(value)
                tar.addfile(info, io.BytesIO(value))
            else:
                info.type, info.linkname = kind, value
                tar.addfile(info)
    return buf.getvalue()


def show(path):
    st = os.lstat(path)
    if stat.S_ISLNK(st.st_mode):
        return "-> " + os.readlink(path)
    if stat.S_ISREG(st.st_mode):
        with open(path) as f:
            return "%s x%d" % (f.read(), st.st_nlink)
    return "dir" if stat.S_ISDIR(st.st_mode) else "fifo"


SYM, HARD, FIFO, REG = tarfile.SYMTYPE, tarfile.LNKTYPE, tarfile.FIFOTYPE, tarfile.REGTYPE
CASES = [
    ("symlink over file", [("keep", SYM, "kdir/k")]),
    ("symlink over symlink", [("sym", SYM, "kdir")]),
    ("symlink over directory", [("full", SYM, "keep")]),
    ("hard link to a file on disk", [("keep", HARD, "kdir/k")]),
    ("hard link over a symlink", [("sym", HARD, "kdir/k")]),
    ("hard link over the same file", [("twin", HARD, "keep")]),
    ("hard link over directory", [("full", HARD, "kdir/k")]),
    ("hard link to nothing", [("keep", HARD, "absent")]),
    ("fifo over file", [("keep", FIFO, "")]),
    ("fifo over symlink", [("sym", FIFO, "")]),
    ("file and link", [("new", REG, b"new"), ("keep", HARD, "new"), ("sym", SYM, "new")]),
]


def main():
    for title, members in CASES:
        for choice in ("fully_trusted", "data"):
            for level in (1, 2):
                with tempfile.TemporaryDirectory() as top:
                    os.mkdir(top + "/kdir")
                    os.mkdir(top + "/full")
                    for name in ("keep", "kdir/k", "full/f"):
                        with open(os.path.join(top, name), "w") as f:
                            f.write("old " + name)
                    os.link(top + "/keep", top + "/twin")
                    os.symlink("keep", top + "/sym")
                    error = "ok"
                    with tarfile.open(fileobj=io.BytesIO(archive(*members)), errorlevel=level) as tar:
                        try:
                            tar.extractall(top, filter=choice)
                        except (tarfile.TarError, OSError, KeyError) as exc:
                            error = type(exc).__name__
                    print(title, choice, level, error, {n: show(os.path.join(top, n)) for n in sorted(os.listdir(top))})


if __name__ == "__main__":
    main()
