#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
# run.py: differential suite of the GNU-style utilities against recorded GNU behaviour (Debian 13: coreutils 9.7,
# bash 5.2, procps, util-linux, glibc tools). Each case of CASES is one bash command line, run in a fresh copy of a fixed
# directory with TZ=UTC; compared are stdout, stderr, the exit status and the directory afterwards (names, types,
# permission bits, sizes, contents, symlink targets, and the mtime of files the case did not just write).
#   run.py record CASES GOLDEN           in the reference system (record.sh runs it in the Debian image)
#   run.py check CASES GOLDEN [DSH]      dialectsh (build/dsh) on a PATH of links to itself only; status 1 on a mismatch
#   --keep (anywhere)                    keep this run's work directory (its path is printed) instead of removing it
# Case prefixes: "?" compares only whether stderr is empty (wording left to us), "~" a known difference: reported and
# counted, never a failure. ONLY=REGEX limits a check to the matching cases; VERBOSE=1 prints the full streams.
import os, sys, re, stat, shutil, subprocess, tempfile, time, hashlib
from concurrent.futures import ThreadPoolExecutor

NAMES = """[ arch b2sum base32 base64 basename cat chgrp chmod chown cksum column comm cp csplit cut date dd df dirname du
echo env envsubst expand expr factor false file fmt fold getent groups head hostname iconv id install join link ln locale
logname ls md5sum mkdir mkfifo mktemp mv nice nl nohup nproc numfmt od paste pathchk pr printenv printf ps pwd readlink
realpath rm rmdir seq sh bash sha1sum sha224sum sha256sum sha384sum sha512sum shred shuf sleep sort split stat stdbuf sum
sync tac tail tee test timeout touch tput tr true truncate tsort tty uname unexpand uniq unlink wc who whoami yes
grep egrep fgrep sed awk find xargs basenc xxd""".split()
T0 = 1577934245  # 2020-01-02 03:04:05 UTC


def put(d, name, data, mode=0o644, mtime=T0):
    p = os.path.join(d, name)
    os.makedirs(os.path.dirname(p), exist_ok=True)
    with open(p, "wb") as f:
        f.write(data if isinstance(data, bytes) else data.encode())
    os.chmod(p, mode)
    os.utime(p, (mtime, mtime))


def fixture(d):
    put(d, "a.txt", "hello\nworld\n")
    put(d, "b.txt", "".join(w + "\n" for w in "one two three four five six seven eight nine ten eleven twelve".split()))
    put(d, "nonl.txt", "no newline")
    put(d, "empty", "")
    put(d, "nums.txt", "10\n9\n100\n-5\n3.5\n1e3\n0x10\n abc\n2\n-0\n+7\n")
    put(d, "human.txt", "1K\n2M\n512\n1G\n3k\n0.5M\n")
    put(d, "ver.txt", "file10\nfile9\nfile1.2\nfile1.10\nv1.2.3\nv1.10\nfile-1\n")
    put(d, "pw.txt", "root:x:0:0:root:/root:/bin/bash\ndaemon:x:1:1:daemon:/usr/sbin:/usr/sbin/nologin\n"
        "bin:x:2:2:bin:/bin:/usr/sbin/nologin\nalice:x:1000:1000:Alice A,,,:/srv/alice:/bin/zsh\n")
    put(d, "ws.txt", "b 2 x\na 10 y\nc 1 z\na 2 w\nB 3 v\n")
    put(d, "dup.txt", "a\na\nb\nB\nb\nc\nc\nc\n")
    put(d, "utf8.txt", "café\nnaïve\n日本語\nzebra\nÉcole\napple\n")
    put(d, "tabs.txt", "a\tb\tc\n1\t2\t3\nx\t\tz\n")
    put(d, "csv.txt", "x,y,z\n1,2,3\n4,,6\n")
    put(d, "long.txt", "The quick brown fox jumps over the lazy dog. " * 6 + "\n\nSecond paragraph here.\n")
    put(d, "bin.dat", bytes(range(256)))
    put(d, "j1.txt", "1 a\n2 b\n3 c\n5 e\n")
    put(d, "j2.txt", "1 x\n3 y\n4 z\n5 w\n")
    put(d, "s1.txt", "apple\nbanana\ncherry\n")
    put(d, "s2.txt", "banana\ncherry\ndate\n")
    put(d, "sp ace.txt", "space\n")
    put(d, "ro.txt", "read only\n", 0o444)
    put(d, "exe.sh", "#!/bin/sh\necho run\n", 0o755)
    put(d, "old.txt", "old\n", mtime=1000000000)
    put(d, "d/x", "x\n")
    put(d, "d/y.txt", "y\n")
    put(d, "d/sub/z", "z\n")
    put(d, "e/.hidden", "h\n")
    for sub in ("d/sub", "d", "e"):
        os.utime(os.path.join(d, sub), (T0, T0))
    os.symlink("a.txt", os.path.join(d, "ln-a"))
    os.symlink("nowhere", os.path.join(d, "dangling"))
    os.symlink("d", os.path.join(d, "ln-d"))
    for p in ("ln-a", "dangling", "ln-d"):
        os.utime(os.path.join(d, p), (T0, T0), follow_symlinks=False)
    os.mkdir(os.path.join(d, "emptydir"))
    os.utime(os.path.join(d, "emptydir"), (T0, T0))


def snap(d, start):
    out = []
    for root, dirs, files in os.walk(d):
        dirs.sort()
        for n in sorted(dirs + files):
            p = os.path.join(root, n)
            st = os.lstat(p)
            rel = esc(os.fsencode(os.path.relpath(p, d))).replace(" ", "\\x20")
            mt = "new" if st.st_mtime >= start - 60 else str(int(st.st_mtime))
            if stat.S_ISLNK(st.st_mode):
                out.append("%s l -> %s" % (rel, esc(os.fsencode(os.readlink(p)))))
            elif stat.S_ISDIR(st.st_mode):
                out.append("%s d %o %s" % (rel, stat.S_IMODE(st.st_mode), mt))
            elif stat.S_ISREG(st.st_mode):
                h = hashlib.sha1(open(p, "rb").read()).hexdigest()[:12] if st.st_mode & 0o444 else "?"
                out.append("%s f %o %d %s %s" % (rel, stat.S_IMODE(st.st_mode), st.st_size, h, mt))
            else:
                out.append("%s %o" % (rel, stat.S_IFMT(st.st_mode)))
    return out


# (the mark of a security label or an ACL after the mode is the file system's; ls -s has the blocks before it)
MODE = re.compile(rb"^((?: *\d+ )?[-dlcbps][-rwxsStT]{9})[.+]", re.M)


# The account running the cases. The golden has @USER@ and @GROUP@ for its names and "@UID@ @GID@" for its numbers side
# by side, so it names no one. A check writes the names of whoever runs it into the golden, not marks into the output:
# a group named as its user, or a short name, is compared as exactly as any other.
def account():
    import pwd, grp
    out = [("@UID@ @GID@", "%d %d" % (os.getuid(), os.getgid()))]
    try:
        out.append(("@USER@", pwd.getpwuid(os.getuid()).pw_name))
        out.append(("@GROUP@", grp.getgrgid(os.getgid()).gr_name))
    except KeyError:
        pass
    return out


ACCOUNT = account()
RECORD = []  # the account's patterns and their marks, in record mode


def norm(b):
    b = MODE.sub(rb"\1", b)
    for pat, rep in RECORD:
        b = pat.sub(rep, b)
    return b


def named(line):
    for mark, name in ACCOUNT:
        line = line.replace(mark, name)
    return line


def esc(b):
    return b.decode("latin-1").encode("unicode_escape").decode("ascii").replace('"', '\\x22')


def run1(case, argv0, exe, path, base):
    d = tempfile.mkdtemp(prefix="c", dir=base)
    os.chmod(d, 0o755)
    w = os.path.join(d, "w")
    os.mkdir(w)
    fixture(w)
    env = {"PATH": path, "TZ": "UTC", "LC_ALL": "C", "HOME": d, "TMPDIR": d, "LANG": "C", "TERM": "dumb",
           "USER": os.environ.get("USER", ""), "LOGNAME": os.environ.get("LOGNAME", "")}
    env.update(EXTRA)
    start = time.time()
    try:
        r = subprocess.run([argv0, "-c", case], executable=exe, cwd=w, env=env, stdin=subprocess.DEVNULL,
                           capture_output=True, timeout=20)
        res = (r.returncode, norm(r.stdout.replace(d.encode(), b"@D@")), norm(r.stderr.replace(d.encode(), b"@D@")))
    except subprocess.TimeoutExpired:
        res = (124, b"", b"TIMEOUT\n")
    tree = snap(w, start)
    subprocess.run(["chmod", "-R", "u+rwx", d], stderr=subprocess.DEVNULL)
    return res + (tree,)


def cases(path):
    out = []
    for line in open(path, encoding="utf-8"):
        line = line.rstrip("\n")
        if line.strip() and not line.startswith("#"):
            out.append(line)
    return out


def body(line):
    return line.lstrip("?~")


BASE = []


def treediff(tree):
    # the directory afterwards as changes against the untouched fixture: "+ ENTRY" new or changed, "- NAME" gone
    name = lambda t: t.split(" ")[0]
    old = {name(t): t for t in BASE}
    new = {name(t): t for t in tree}
    out = ["+ " + new[n] for n in sorted(new) if old.get(n) != new[n]]
    return out + ["- " + n for n in sorted(old) if n not in new]


def fmt(res):
    st, o, e, tree = res
    return ["status %d" % st, 'out "%s"' % esc(o), 'err "%s"' % esc(e)] + ["tree " + t for t in treediff(tree)]


def run_all(cs, argv0, exe, path):
    base = tempfile.mkdtemp(prefix="run", dir=WORK)
    w = os.path.join(base, "fixture")
    os.mkdir(w)
    fixture(w)
    BASE[:] = snap(w, time.time())
    with ThreadPoolExecutor(int(os.environ.get("JOBS", "3"))) as ex:
        return list(ex.map(lambda c: run1(body(c), argv0, exe, path, base), cs))


def load_golden(path):
    g, cur = {}, None
    for line in open(path, encoding="ascii"):
        line = line.rstrip("\n")
        if line.startswith("@@ "):
            cur = []
            g[line[3:]] = cur
        elif cur is not None and line:
            cur.append(line)
    return g


EXTRA = {}
# Each run makes one directory of its own below GNU_WORK (by default build/gnu-work beside this tree) and removes it
# when it ends, unreadable directories made readable again first; --keep leaves it for a look (the cases run rm, so
# they stay inside it)
WORK = os.environ.get("GNU_WORK") or os.path.join(os.path.dirname(os.path.abspath(__file__)), "../../build/gnu-work")


def unlock_tree(d):
    for top, dirs, _ in os.walk(d):
        for n in dirs:
            p = os.path.join(top, n)
            if not os.path.islink(p):
                try:
                    os.chmod(p, 0o755)
                except OSError:
                    pass


def main():
    global WORK
    os.umask(0o022)  # as the reference's; a login on Debian and Ubuntu can have 002
    keep = "--keep" in sys.argv
    sys.argv[:] = [a for a in sys.argv if a != "--keep"]
    os.makedirs(WORK, exist_ok=True)
    WORK = tempfile.mkdtemp(prefix="gnu.", dir=WORK)
    try:
        return main1(sys.argv[1:4])
    finally:
        if keep:
            print("run.py: work directory kept:", WORK, file=sys.stderr)
        else:
            unlock_tree(WORK)
            shutil.rmtree(WORK, ignore_errors=True)


def main1(args):
    mode, casef, goldf = args
    cs = cases(casef)
    if mode == "record":
        if len({n for _, n in ACCOUNT}) != 3 or min(len(n) for _, n in ACCOUNT) < 3 or not os.getuid():
            sys.exit("run.py: record as an account that is not root, with a group of another name")
        RECORD[:] = [(re.compile(rb"(?<![\w.-])" + re.escape(n.encode()) + rb"(?![\w.-])"), m.encode()) for m, n in ACCOUNT]
        res = run_all(cs, "bash", shutil.which("bash"), "/usr/local/bin:/usr/bin:/bin")
        with open(goldf, "w", encoding="ascii") as f:
            f.write("# generated by t/gnu/record.sh from %s: GNU reference results, do not edit\n" % os.path.basename(casef))
            for c, r in zip(cs, res):
                f.write("@@ %s\n%s\n" % (esc(body(c).encode()), "\n".join(fmt(r))))
        return 0
    dsh = os.path.abspath(sys.argv[4] if len(sys.argv) > 4 else os.path.join(os.path.dirname(__file__), "../../build/dsh"))
    farm = tempfile.mkdtemp(prefix="farm", dir=WORK)
    for n in NAMES:
        os.symlink(dsh, os.path.join(farm, n))
    gold = load_golden(goldf)
    only = re.compile(os.environ["ONLY"]) if os.environ.get("ONLY") else None
    if only:
        cs = [c for c in cs if only.search(body(c))]
    res = run_all(cs, "bash", os.path.join(farm, "bash"), farm)
    ok = bad = known = miss = fixed = 0
    for c, r in zip(cs, res):
        want = gold.get(esc(body(c).encode()))
        if want is None:
            miss += 1
            print("NOREF", body(c))
            continue
        want, got = [named(x) for x in want], fmt(r)
        if c.startswith("?") or c.startswith("~?"):
            got = [("err %s" % ("-" if x != 'err ""' else '""')) if x.startswith("err ") else x for x in got]
            want = [("err %s" % ("-" if x != 'err ""' else '""')) if x.startswith("err ") else x for x in want]
        same = got == want
        if c.startswith("~"):
            known += 1
            fixed += same
            print(("KNOWN-NOW-OK " if same else "KNOWN ") + body(c))
            continue
        if same:
            ok += 1
            # (GNU_OK=1: a line per passing case, which t/check.sh counts)
            if os.environ.get("GNU_OK"):
                print("ok", body(c))
            continue
        bad += 1
        print("FAIL", body(c))
        for a, b in zip(want + [""] * len(got), got + [""] * len(want)):
            if a != b:
                print("   want:", a[:400] if not os.environ.get("VERBOSE") else a)
                print("   got: ", b[:400] if not os.environ.get("VERBOSE") else b)
    print("gnu %s: %d ok, %d FAIL, %d known (%d now pass), %d without reference" %
          (os.path.basename(casef), ok, bad, known, fixed, miss))
    return 1 if bad or miss else 0


if __name__ == "__main__":
    sys.exit(main())
