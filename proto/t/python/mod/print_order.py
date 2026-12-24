# SPDX-License-Identifier: MIT
# What print and writelines have written when the str() of an argument raises or prints itself, or an item is no string
import io, os, subprocess, sys, tempfile

class Bad:
    def __str__(self): raise ValueError("bad")
class Talks:
    def __init__(self, text, file=None): self.text, self.file = text, file
    def __str__(self):
        print("(", self.text, ")", file=self.file)
        return self.text
class Own:
    def __init__(self): self.got = []
    def write(self, text): self.got.append(text)
def t(f):
    try: r = f()
    except Exception as e: r = type(e).__name__, str(e)
    print(r, flush=True)
def items(*all):
    for x in all:
        if x is None: raise KeyError("item")
        yield x
def talk():
    yield "one"
    print("inside")
    yield "two\n"

o = Own()
print("a", 1, None, file=o); print(file=o); print("x", end="", file=o); print("", end="", file=o)
print(o.got)
t(lambda: print("a", Bad()))
t(lambda: print(Bad(), "a"))
t(lambda: print("a", "b", Bad(), "c", sep="-"))
t(lambda: print("a", Talks("t"), "c", Talks("u")))
t(lambda: print(Talks("t"), "c", Talks(Talks("in"))))
t(lambda: print("a", "\ud800"))
t(lambda: print("a", [1], True, None, 1.5, 2 ** 70, b"x", sep="|", end="$\n"))
t(lambda: print("a", 10 ** 5000))
t(lambda: sys.stdout.writelines(["a", "b\n", 1, "c\n"]))
t(lambda: sys.stdout.writelines("xyz\n"))
t(lambda: sys.stdout.writelines(items("a", "b\n", "c", None, "d")))
t(lambda: sys.stdout.writelines(talk()))
t(lambda: sys.stdout.buffer.writelines([b"q\n", "r"]))
name = tempfile.mkdtemp() + "/f"
def content():
    with open(name, "rb") as f: return f.read()
for kw in {}, {"newline": "\r\n"}, {"encoding": "ascii", "errors": "replace"}, {"encoding": "ascii"}:
    with open(name, "w", **kw) as f:
        t(lambda: print("a", "\xe9", [1], "b\n", file=f))
        t(lambda: f.writelines(["x\n", "\xff\n", "y"]))
        t(lambda: print("a", Talks("k", f), Bad(), file=f))
        print(f.tell())
    print(content())
t(lambda: print("a", file=f))
t(lambda: f.writelines(["a"]))
with open(name) as f:
    t(lambda: print("a", file=f))
with open(name, "wb") as f:
    t(lambda: print("a", "b", file=f))
    t(lambda: f.writelines(items(b"1", b"2\n", None)))
print(content())
# a bound on what is kept: the parts of a very long call, with and without the ends of lines
with open(name, "w") as f:
    f.writelines("ab" * 1000 for _ in range(1500))
    f.writelines(["c" * 3000000, "\n"])
    f.writelines(["de\n"] * 100000)
    print(*range(200000), file=f)
data = content()
print(len(data), data[:3000000] == b"ab" * 1500000, data[-7:])
with open(name, "w+") as f:
    class Tells:
        def __str__(self): return str(f.tell())
    print("abc", Tells(), file=f)
    f.seek(0)
    print(repr(f.read()))
s = io.StringIO()
class Looks:
    def __str__(self): return repr(s.getvalue())
print("a", Looks(), file=s)
print(repr(s.getvalue()))
q = subprocess.Popen(["od", "-An", "-tx1"], stdin=subprocess.PIPE, encoding="latin-1")
t(lambda: print("a", "\xe9", file=q.stdin))
t(lambda: print("a", "€", file=q.stdin))
q.stdin.close()
q.wait()
os.unlink(name)
os.rmdir(os.path.dirname(name))
