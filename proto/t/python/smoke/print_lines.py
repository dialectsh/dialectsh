# SPDX-License-Identifier: MIT
# What one print or writelines writes stays in one piece when several threads write to a full pipe.
# Not in mod/: CPython cuts a line in two now and then
import os, signal, subprocess, sys, time

HEAD = '''import threading
def go(write):
    all = [threading.Thread(target=lambda c=c: [write(c) for _ in range(TIMES)]) for c in "abcdef"]
    for t in all: t.start()
    for t in all: t.join()
'''
FORMS = {
    "print": "import sys; f = sys.FILE; go(lambda c: print(c * SIZE, file=f))",
    "parts": "import sys; f = sys.FILE; go(lambda c: print(c * (SIZE - 2), c, [], sep='', end=c + '\\n', file=f))",
    "writelines": "import sys; f = sys.FILE; go(lambda c: f.writelines([c * SIZE, '\\n']))",
    "generator": "import sys; f = sys.FILE; go(lambda c: f.writelines(x for x in (c * SIZE, '\\n')))",
    "bytes": "import sys; f = sys.FILE.buffer; go(lambda c: f.writelines([c.encode() * SIZE, b'\\n']))",
    "wrapper": "import io, sys; f = io.TextIOWrapper(sys.FILE.buffer, encoding='latin-1'); go(lambda c: print(c * SIZE, file=f)); f.flush()",
    "without sys": "go(lambda c: print(c * SIZE))",
}

def cut(form, name, size, times):
    """lines, and how many of them are not one thread's"""
    program = (HEAD + FORMS[form]).replace("FILE", name).replace("SIZE", str(size)).replace("TIMES", str(times))
    p = subprocess.Popen([sys.executable, "-c", program], **{name.strip("_"): subprocess.PIPE})
    f = getattr(p, name.strip("_"))
    time.sleep(.1)
    data = []
    while part := os.read(f.fileno(), 20000):
        data.append(part)
        time.sleep(.0005)
    f.close()
    lines = [line.replace(b"[]", line[:1]) for line in b"".join(data).split(b"\n")]
    return p.wait(), len(lines) - 1, sum(len(set(line)) != 1 or len(line) not in (size, size + 1) for line in lines[:-1])

for form in FORMS:
    for name in ("stdout",) if form == "without sys" else ("stdout", "stderr"):
        print(form, name, cut(form, name, 5000, 25), cut(form, name, 50, 300))
print("__stdout__", cut("print", "__stdout__", 5000, 25))

# a signal's handler that prints while a print waits for room: its text comes after the whole line
PROGRAM = """import signal, sys
signal.signal(signal.SIGUSR1, lambda *a: print("handler"))
print("ready", file=sys.stderr)
print("m" * 300000)
"""
p = subprocess.Popen([sys.executable, "-c", PROGRAM], stdout=subprocess.PIPE, stderr=subprocess.PIPE)
p.stderr.readline()
p.stdout.read(1)
time.sleep(.1)
p.send_signal(signal.SIGUSR1)
time.sleep(.1)
print("handler", p.stdout.read() == b"m" * 299999 + b"\nhandler\n", p.wait())
