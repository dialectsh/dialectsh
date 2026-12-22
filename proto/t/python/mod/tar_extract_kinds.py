# SPDX-License-Identifier: MIT
# Extraction makes symlinks, hard links, FIFOs and directories; the filters reject what they must.
import io, os, stat, tarfile, tempfile
buf = io.BytesIO()
with tarfile.open(fileobj=buf, mode="w") as t:
    for name, kind, link in [("d/", tarfile.DIRTYPE, ""), ("d/f", tarfile.REGTYPE, ""), ("d/s", tarfile.SYMTYPE, "f"),
                             ("d/h", tarfile.LNKTYPE, "d/f"), ("p", tarfile.FIFOTYPE, "")]:
        info = tarfile.TarInfo(name)
        info.type, info.linkname, info.mode = kind, link, 0o755
        data = b"hello" if kind == tarfile.REGTYPE else b""
        info.size = len(data)
        t.addfile(info, io.BytesIO(data) if data else None)
with tempfile.TemporaryDirectory() as root:
    for flt in ("fully_trusted", "tar", "data"):
        buf.seek(0)
        dest = os.path.join(root, flt)
        with tarfile.open(fileobj=buf) as t:
            try:
                t.extractall(dest, filter=flt)
            except tarfile.FilterError as exc:
                print(flt, type(exc).__name__, exc)
        found = []
        for base, dirs, files in sorted(os.walk(dest)):
            for name in sorted(dirs + files):
                full = os.path.join(base, name)
                st = os.lstat(full)
                kind = "l" if stat.S_ISLNK(st.st_mode) else "p" if stat.S_ISFIFO(st.st_mode) else \
                    "d" if stat.S_ISDIR(st.st_mode) else "f"
                found.append((os.path.relpath(full, dest), kind, st.st_nlink if kind == "f" else 0))
        print(flt, found)
    buf.seek(0)
    with tarfile.open(fileobj=buf) as t:
        t.extract("d/s", os.path.join(root, "one"), filter="data")
        print(os.readlink(os.path.join(root, "one", "d", "s")))
    evil = io.BytesIO()
    with tarfile.open(fileobj=evil, mode="w") as t:
        for name, link in [("up", "../../x"), ("abs", "/etc/passwd"), ("", ".")]:
            info = tarfile.TarInfo(name)
            info.type, info.linkname = tarfile.SYMTYPE, link
            t.addfile(info)
    for member in tarfile.open(fileobj=io.BytesIO(evil.getvalue())).getmembers():
        try:
            tarfile.data_filter(member, root)
        except tarfile.FilterError as exc:
            print(type(exc).__name__, exc.tarinfo.name == member.name)
