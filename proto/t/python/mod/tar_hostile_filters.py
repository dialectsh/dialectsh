# SPDX-License-Identifier: MIT
# Archives that try to write outside the destination, under each named filter, as CPython 3.13 handles them.
# smoke/tar_safe_default.py runs the same archives without a filter, where dialectsh differs from 3.13 on purpose.
import io, os, tarfile, tempfile


def archive(members):
    buf = io.BytesIO()
    with tarfile.open(fileobj=buf, mode="w") as tar:
        for name, kind, value in members:
            info = tarfile.TarInfo(name)
            info.mode = 0o755
            if kind == "file":
                info.size = len(value)
                tar.addfile(info, io.BytesIO(value))
                continue
            info.type = {"dir": tarfile.DIRTYPE, "sym": tarfile.SYMTYPE, "hard": tarfile.LNKTYPE}[kind]
            info.linkname = value
            tar.addfile(info)
    return buf.getvalue()


def long_path(outer):
    # Links whose resolved path passes PATH_MAX, so a resolver that gives up there sees no link after it.
    steps = "abcdefghijklmnop"
    part = "d" * ((4096 - len(outer) - 6) // (len(steps) + 1))
    members, path = [], ""
    for step in steps:
        members += [(path + part, "dir", ""), (path + step, "sym", part)]
        path += part + "/"
    link = "/".join(steps) + "/" + "l" * 254
    return members + [(link, "sym", "/".join([".."] * len(steps))), ("out", "sym", link + "/.."),
                      ("out/evil", "file", b"evil")]


def hostile(outer):
    return [
        ("dotdot", [("../evil", "file", b"evil")]),
        ("absolute", [(outer + "/evil", "file", b"evil")]),
        ("through symlink", [("link", "sym", "../victim"), ("link/evil", "file", b"evil")]),
        ("absolute symlink", [("link", "sym", outer + "/victim"), ("link/evil", "file", b"evil")]),
        ("symlink then file", [("s", "sym", "../flag"), ("s", "file", b"evil")]),
        ("hard link", [("h", "hard", "../flag"), ("h", "file", b"evil")]),
        ("chain", [("d", "dir", ""), ("d/up", "sym", ".."), ("d/up/up", "sym", ".."), ("up/evil", "file", b"evil")]),
        ("long path", long_path(outer)),
    ]


def outside(outer):
    # Everything beside the destination, with contents.
    found = []
    for base, dirs, files in os.walk(outer):
        if base == outer:
            dirs.remove("dest")
        for name in sorted(files):
            with open(os.path.join(base, name)) as f:
                found.append((os.path.relpath(os.path.join(base, name), outer), f.read()))
    return found


def attempt(index, extract):
    """extract(data, dest) one archive in a new tree: its name, the error, whether anything outside changed."""
    with tempfile.TemporaryDirectory() as top:
        outer = os.path.realpath(top)
        os.mkdir(outer + "/dest")
        os.mkdir(outer + "/victim")
        with open(outer + "/flag", "w") as f:
            f.write("keep")
        name, members = hostile(outer)[index]
        error = "no error"
        try:
            extract(archive(members), outer + "/dest")
        except (tarfile.TarError, OSError, KeyError) as exc:
            error = type(exc).__name__
        return name, error, "contained" if outside(outer) == [("flag", "keep")] else "ESCAPED"


COUNT = len(hostile("/"))


def main():
    for choice in ("fully_trusted", "tar", "data"):
        for level in (1, 0):
            def extract(data, dest):
                with tarfile.open(fileobj=io.BytesIO(data), errorlevel=level) as tar:
                    tar.extractall(dest, filter=choice)
            for index in range(COUNT):
                print(choice, level, *attempt(index, extract), sep=": ")


if __name__ == "__main__":
    main()
