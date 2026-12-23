#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
# gnuref.py CASES [DSH]: differential regression suite against recorded GNU behaviour (Debian 13: findutils 4.10,
# tar 1.35, gzip 1.13, gawk 5.2). Each line of CASES is one shell command line, run in a fresh copy of a fixed tree
# (made here, the same on both sides). Compared: stdout, stderr (the shell's own "sh: 1:" prefix dropped), exit status
# and the resulting tree (names, modes, contents, mtimes other than recent ones; *.gz *.bz2 *.xz decompressed, tar
# archives by member list). The GNU results live in CASES.golden (JSON), so the suite needs no container to run.
#   gnuref.py --record CASES     re-record the golden file in the Debian image (podman, IMAGE overrides it)
#   --keep (first argument)      keep this run's directory under GNUREF_ROOT (its path is printed) instead of removing it
# Lines: "#" comment, "~CMD" a known difference (printed, not a failure), "@CMD" compares stdout and stderr as sorted
# lines (directory order differs between file systems), "#= GNU => OURS" a wording we keep on purpose (our own words
# for a GNU sentence, kept by the GPL audit): GNU's text is read as ours. LOC sets LC_ALL, TZ is UTC.
import base64, bz2, grp, pwd, gzip, hashlib, io, json, lzma, os, shutil, stat, subprocess, sys, tarfile, tempfile, time

IMAGE = os.environ.get("IMAGE", "localhost/appu-vtree-test:2")
# Every run makes one directory of its own under ROOT (fixed, GNUREF_ROOT overrides it) for its case trees and removes
# it when it ends, unreadable directories made readable again first (--keep leaves it)
ROOT = os.environ.get("GNUREF_ROOT", "/tmp/gnuref-runs")
RUN = []


def cleanup(keep):
    if not RUN:
        return
    if keep:
        print("gnuref: run directory kept:", RUN[0], file=sys.stderr)
        return
    unlock(RUN[0])
    shutil.rmtree(RUN[0], ignore_errors=True)
    try:
        os.rmdir(ROOT)  # only when no other run is using it
    except OSError:
        pass


def scratch(prefix):
    if not RUN:
        os.makedirs(ROOT, exist_ok=True)
        RUN.append(tempfile.mkdtemp(prefix="run.", dir=ROOT))
    return tempfile.mkdtemp(prefix=prefix, dir=RUN[0])
OLD, MID, NEW = 1000000000, 1300000000, 4000000000  # 2001, 2011, 2096
here = os.path.dirname(os.path.abspath(__file__))


def w(d, name, data, mtime=OLD, mode=0o644):
    p = os.path.join(d, name)
    os.makedirs(os.path.dirname(p), exist_ok=True)
    with open(p, "wb") as f:
        f.write(data if isinstance(data, bytes) else data.encode())
    os.chmod(p, mode)
    os.utime(p, (mtime, mtime))


def mktar(d, name, fmt, long=False):
    ti = tarfile.TarInfo
    buf = io.BytesIO()
    with tarfile.open(fileobj=buf, mode="w", format=fmt) as t:
        def add(n, data=b"", typ=tarfile.REGTYPE, mode=0o644, link=""):
            i = ti(n); i.type = typ; i.mode = mode; i.mtime = MID; i.uname = "u1"; i.gname = "g1"
            i.uid = i.gid = 1234; i.linkname = link; i.size = len(data) if typ == tarfile.REGTYPE else 0
            t.addfile(i, io.BytesIO(data) if typ == tarfile.REGTYPE else None)
        add("top/", typ=tarfile.DIRTYPE, mode=0o755)
        add("top/f1.txt", b"one\n")
        add("top/sub/", typ=tarfile.DIRTYPE, mode=0o750)
        add("top/sub/f2.txt", b"two\n" * 100, mode=0o600)
        add("top/x.sh", b"#!/bin/sh\necho x\n", mode=0o755)
        add("top/sl", typ=tarfile.SYMTYPE, mode=0o777, link="f1.txt")
        add("top/hl", typ=tarfile.LNKTYPE, link="top/f1.txt")
        if long:
            add("top/" + "L" * 120 + "/" + "n" * 110 + ".txt", b"long\n")
    raw = buf.getvalue()
    w(d, name, raw)
    return raw


def fixture(d):
    w(d, "a.txt", "hello hello hello\nworld\n" * 3)
    w(d, "b.txt", "second file\n", MID)
    w(d, "empty", "")
    w(d, "big.txt", "".join("line %d some text\n" % i for i in range(2000)), MID)
    w(d, "bin.dat", bytes(range(256)) * 300)
    w(d, "future.txt", "later\n", NEW)
    w(d, "x.sh", "#!/bin/sh\necho x \"$@\"\n", mode=0o755)
    w(d, "p600", "p\n", mode=0o600)
    w(d, "p4755", "s\n", mode=0o4755)
    w(d, "p2711", "g\n", mode=0o2711)
    w(d, "sp ace.txt", "space\n")
    w(d, "nl\nname", "newline\n")
    w(d, "Upper.TXT", "UP\n")
    w(d, "sub/c.txt", "nested\n")
    w(d, "sub/.hidden", "h\n")
    w(d, "sub/deep/d.txt", "deep\n" * 600, MID)
    w(d, "sub/deep/e.c", "int main(void){return 0;}\n")
    w(d, "k1024", b"k" * 1024)
    w(d, "k1025", b"k" * 1025)
    w(d, "m1", b"")
    os.truncate(d + "/m1", 1048576)
    os.utime(d + "/m1", (OLD, OLD))
    w(d, "words", "alpha beta\ngamma\n\ndelta 'q' \"dq\" back\\slash\nend\nEOF\nafter\n")
    w(d, "nul0", b"one\0two words\0three\0")
    w(d, "nums", "".join("%d\n" % i for i in range(1, 31)))
    w(d, "data.txt", "name age city\nalice 30 paris\nbob 4 rome\ncharlotte 100 new-york\ndave 30 oslo\n")
    w(d, "csv.txt", "a,b,c\n1,22,333\nxx,,y\n\"q,1\",2,3\n")
    w(d, "colon.txt", "root:x:0:0:root:/root:/bin/bash\nbin:x:1:1:bin:/bin:/usr/sbin/nologin\nuser:x:1001:100::/var/empty:/bin/sh\n")
    w(d, "uni.txt", "café 日本 x\nnaïve y\n")
    w(d, "crlf.txt", b"a b\r\nc d\r\n")
    w(d, "ws.txt", "  lead  and   trail  \n\tx\ty\t\n")
    w(d, "f1", "1\n2\n3\n")
    w(d, "f2", "x\ny\n")
    w(d, "prog.awk", "{ n += NF } END { print n }\n")
    gz = lambda b: gzip.compress(b, mtime=MID)
    w(d, "g.txt.gz", gz(b"gzipped text\n" * 20), MID)
    w(d, "two.gz", gz(b"part one\n") + gz(b"part two\n"), MID)
    w(d, "bad.gz", "not gzip data\n")
    w(d, "trunc.gz", gz(b"truncated stream\n" * 50)[:-12])
    raw = mktar(d, "ustar.tar", tarfile.USTAR_FORMAT)
    mktar(d, "gnu.tar", tarfile.GNU_FORMAT, long=True)
    mktar(d, "pax.tar", tarfile.PAX_FORMAT, long=True)
    w(d, "ustar.tar.gz", gz(raw))
    w(d, "ustar.tgz", gz(raw))
    w(d, "ustar.tar.bz2", bz2.compress(raw))
    w(d, "ustar.tar.xz", lzma.compress(raw))
    w(d, "evil.tar", evil())
    w(d, "nottar.tar", "this is not a tar archive\n" * 30)
    w(d, "list.T", "a.txt\nsub/c.txt\n")
    os.makedirs(d + "/emptydir")
    os.makedirs(d + "/noread")
    w(d, "noread/hidden.txt", "x\n")
    os.symlink("a.txt", d + "/link")
    os.symlink("nowhere", d + "/dangling")
    os.symlink("sub", d + "/dirlink")
    os.link(d + "/a.txt", d + "/hard")
    for x in ("link", "dangling", "dirlink"):
        os.utime(d + "/" + x, (OLD, OLD), follow_symlinks=False)
    for root, ds, fs in os.walk(d, topdown=False):
        for x in ds:
            p = os.path.join(root, x)
            if not os.path.islink(p):
                os.utime(p, (OLD, OLD))
    os.utime(d + "/sub/deep", (MID, MID))
    os.chmod(d + "/noread", 0)
    os.utime(d, (OLD, OLD))


def evil():
    buf = io.BytesIO()
    with tarfile.open(fileobj=buf, mode="w", format=tarfile.USTAR_FORMAT) as t:
        for n in ("../escape.txt", "/abs.txt", "ok.txt"):
            i = tarfile.TarInfo(n); i.size = 2; i.mtime = MID
            t.addfile(i, io.BytesIO(b"x\n"))
    return buf.getvalue()


def unpack(name, b):
    for ext, f in ((".gz", gzip.decompress), (".tgz", gzip.decompress), (".bz2", bz2.decompress),
                   (".xz", lzma.decompress)):
        if name.endswith(ext):
            try:
                return f(b), name[:-len(ext)] + (".tar" if ext == ".tgz" else "")
            except Exception:
                return b, name
    return b, name


def recent(t, now):
    return abs(t - now) < 86400 * 2


def tarlist(b, now):
    try:
        t = tarfile.open(fileobj=io.BytesIO(b), mode="r:")
        r = []
        for m in t.getmembers():
            h = hashlib.sha1(t.extractfile(m).read()).hexdigest()[:10] if m.isreg() else ""
            mt = "new" if recent(m.mtime, now) else int(m.mtime)
            r.append([m.name, m.type.decode("latin-1"), oct(m.mode), m.size, m.linkname, h, mt, m.uname, m.gname])
        return r
    except Exception as e:
        return "untar: " + type(e).__name__


def snap(d, now):
    out = []
    for root, ds, fs in os.walk(d):
        ds.sort()
        for f in sorted(fs) + sorted(x for x in ds if os.path.islink(os.path.join(root, x))):
            p = os.path.join(root, f)
            rel = os.path.relpath(p, d)
            if os.path.islink(p):
                out.append([rel, "link", os.readlink(p)])
                continue
            st = os.lstat(p)
            mt = "new" if recent(st.st_mtime, now) else int(st.st_mtime)
            if not stat.S_ISREG(st.st_mode):
                out.append([rel, oct(st.st_mode), mt])
                continue
            try:
                b = open(p, "rb").read()
            except OSError as e:
                out.append([rel, oct(st.st_mode), "unreadable " + e.strerror])
                continue
            b, n = unpack(f, b)
            ent = [rel, oct(stat.S_IMODE(st.st_mode)), st.st_nlink, mt, hashlib.sha1(b).hexdigest()[:12], len(b)]
            if n.endswith(".tar"):
                # an archive by its length, first header's magic and sorted members (directory order differs)
                t = tarlist(b, now)
                ent[4] = b[257:265].decode("latin-1")
                ent.append(sorted(t) if isinstance(t, list) else t)
            out.append(ent)
        for x in ds:
            p = os.path.join(root, x)
            if not os.path.islink(p):
                st = os.lstat(p)
                out.append([os.path.relpath(p, d) + "/", oct(stat.S_IMODE(st.st_mode)),
                            "new" if recent(st.st_mtime, now) else int(st.st_mtime)])
    return out


def unlock(d):
    for root, ds, fs in os.walk(d):
        for x in ds:
            p = os.path.join(root, x)
            if not os.path.islink(p):
                try:
                    os.chmod(p, 0o755)
                except OSError:
                    pass


BASE = []


def delta(tree, now):
    # the tree as a change to the fresh fixture's: entries added or changed, names of entries changed or gone
    if not BASE:
        d = scratch("base.")
        fixture(d + "/w")
        BASE.append(snap(d + "/w", now))
        unlock(d)
    base = BASE[0]
    return [[x for x in tree if x not in base], [x[0] for x in base if x not in tree]]


# the account running the suite is not part of a result: its user and group names read as USER and GROUP
WHO = [(pwd.getpwuid(os.getuid()).pw_name, "USER"), (grp.getgrgid(os.getgid()).gr_name, "GROUP")]


def anon(x):
    if isinstance(x, bytes):
        for name, word in WHO[:1] + [w for w in WHO[1:] if w[0] != "users"]:
            if len(name) >= 3:
                x = x.replace(name.encode(), word.encode())
        return x
    if isinstance(x, list):
        return [anon(y) for y in x]
    if isinstance(x, str):
        return dict(WHO).get(x, x)
    return x


def norm(err):
    lines = err.split(b"\n")
    for i, x in enumerate(lines):
        j = x.find(b"sh: ")
        if 0 <= j and x[:j].find(b" ") < 0 and x[j + 4:j + 6] in (b"1:", b"li"):
            k = x.find(b": ", j + 4)
            lines[i] = x[k + 2:] if k > 0 else x
    return b"\n".join(lines)


def cases_of(path):
    for line in open(path, encoding="utf-8"):
        line = line.rstrip("\n")
        if line and not line.startswith("#"):
            yield line.startswith("~"), line.lstrip("~")


def srt(b):
    t = b.endswith(b"\n")
    x = sorted(b[:-1].split(b"\n") if t else b.split(b"\n")) if b else []
    return b"\n".join(x) + (b"\n" if t else b"")


def run(argv, line, extra_env):
    d = scratch("case.")
    os.chmod(d, 0o755)
    w_ = os.path.join(d, "w")
    os.makedirs(w_)
    fixture(w_)
    env = dict(LC_ALL=os.environ.get("LOC", "C"), TZ="UTC", HOME=d, LANG="C", **extra_env)
    now = time.time()
    try:
        r = subprocess.run(argv + [line.lstrip("@")], cwd=w_, capture_output=True, stdin=subprocess.DEVNULL, env=env, timeout=60)
        res = (anon(r.stdout), anon(norm(r.stderr)), r.returncode)
        if line.startswith("@"):
            res = (srt(res[0]), srt(res[1]), res[2])
    except subprocess.TimeoutExpired:
        res = (b"", b"TIMEOUT", 124)
    s = anon(delta(snap(w_, now), now))
    unlock(d)
    return {"out": base64.b64encode(res[0]).decode(), "err": base64.b64encode(res[1]).decode(), "rc": res[2], "tree": s}


def record_inner(cases, out):
    g = {}
    for _, line in cases_of(cases):
        g[line] = run(["bash", "-c"], line, {"PATH": "/usr/bin:/bin"})
    json.dump(g, open(out, "w"), indent=0, sort_keys=True)


def record(cases):
    cases = os.path.abspath(cases)
    tmp = scratch("record.")
    shutil.copy(__file__, tmp + "/gnuref.py")
    shutil.copy(cases, tmp + "/cases")
    uid = os.getuid()
    subprocess.run(["podman", "run", "--rm", "--network", "none", "--userns=keep-id", "--user", str(uid),
                    "-v", tmp + ":/r:Z", "-w", "/r", IMAGE, "python3", "-I", "/r/gnuref.py", "--inner", "/r/cases",
                    "/r/golden"], check=True)
    shutil.copy(tmp + "/golden", cases + ".golden")
    print("recorded", cases + ".golden")


def show(tag, a, b, field):
    x, y = base64.b64decode(a[field]), base64.b64decode(b[field])
    if x != y:
        print("   %s gnu: %r\n   %s dsh: %r" % (tag, x[:400], tag, y[:400]))


def wording(cases):
    pairs = []
    for line in open(cases, encoding="utf-8"):
        if line.startswith("#= ") and " => " in line:
            a, b = line[3:].rstrip("\n").split(" => ", 1)
            pairs.append((a.encode(), b.encode()))
    return pairs


def reword(g, pairs):
    for f in ("out", "err"):
        x = base64.b64decode(g[f])
        for a, b in pairs:
            x = x.replace(a, b)
        g[f] = base64.b64encode(x).decode()


def check(cases, dsh):
    golden = json.load(open(cases + ".golden"))
    pairs = wording(cases)
    for g in golden.values():
        reword(g, pairs)
    bind = scratch("bin.")
    ok = bad = known = 0
    caselines = os.environ.get("CASE_LINES")  # set by t/check.sh --full: a line for each case that passes too
    for isknown, line in cases_of(cases):
        g = golden.get(line)
        if g is None:
            print("FAIL NO GOLDEN (record again):", line)
            bad += 1
            continue
        s = run([dsh, "-c"], line, {"PATH": bind})
        same = (g["out"], g["err"], g["rc"], g["tree"]) == (s["out"], s["err"], s["rc"], s["tree"])
        if same:
            ok += 1
            if caselines:
                print("ok", line)
            continue
        if isknown:
            known += 1
            print("KNOWN-DIFF", line)
            continue
        bad += 1
        print("FAIL", line)
        show("stdout", g, s, "out")
        show("stderr", g, s, "err")
        if g["rc"] != s["rc"]:
            print("   rc gnu", g["rc"], "dsh", s["rc"])
        if g["tree"] != s["tree"]:
            print("   tree gnu:", [x for x in g["tree"] if x not in s["tree"]][:3])
            print("   tree dsh:", [x for x in s["tree"] if x not in g["tree"]][:3])
    print("gnuref %s: %d ok, %d FAIL, %d known differences" % (os.path.basename(cases), ok, bad, known))
    return 1 if bad else 0


def main(a):
    if a[:1] == ["--inner"]:
        record_inner(a[1], a[2])
    elif a[:1] == ["--record"]:
        record(a[1])
    else:
        dsh = os.path.abspath(a[1]) if len(a) > 1 else os.path.join(here, "../../build/dsh")
        return check(a[0], dsh)
    return 0


if __name__ == "__main__":
    keep = sys.argv[1:2] == ["--keep"]
    try:
        rc = main(sys.argv[1 + keep:])
    finally:
        cleanup(keep)
    sys.exit(rc)
