# SPDX-License-Identifier: MIT
# A daemon thread's write to a pipe that still waits for room when the program ends: the rest is written at the exit.
# Not in mod/: CPython aborts there now and then ("could not acquire lock for BufferedWriter at interpreter shutdown")
import os, signal, socket, subprocess, sys, time

PROG = '''import signal, sys, threading, time
how, f = sys.argv[1], getattr(sys, sys.argv[2])
if how == "handler": signal.signal(signal.SIGTERM, lambda *a: sys.exit(5))
signal.signal(signal.SIGINT, signal.default_int_handler)
signal.setitimer(signal.ITIMER_REAL, 60)  # (a fault here must not leave a process behind)
begun = []
def write(c):
    begun.append(c)
    f.write(c * 150000 + "\\n")
for c in "ab": threading.Thread(target=write, args=(c,), daemon=True).start()
while len(begun) < 2: time.sleep(.01)
if how == "exit": sys.exit(3)
if how == "raise": raise ValueError("no")
if how == "handler": time.sleep(60)
'''
PIPE, DEVNULL = subprocess.PIPE, subprocess.DEVNULL

def start(how, name="stdout"):
    p = subprocess.Popen([sys.executable, "-c", PROG, how, name], **{"stdout": DEVNULL, "stderr": DEVNULL, name: PIPE})
    first = getattr(p, name).read(1)  # (it has begun to write)
    time.sleep(.3)
    return p, getattr(p, name), first

def used(pid):
    """the processor time of a process in seconds, None when it has ended"""
    try:
        with open(f"/proc/{pid}/stat") as f: field = f.read().rsplit(")", 1)[1].split()
    except OSError: return None
    return None if field[0] in "ZX" else (int(field[11]) + int(field[12])) / 100

def ends(pid):
    end = time.time() + 20
    while used(pid) is not None:
        if time.time() > end:
            subprocess.run(["kill", "-9", str(pid)])
            return False
        time.sleep(.02)
    return True

for name in "stdout", "stderr":
    for how in "end", "exit", "raise":
        p, f, text = start(how, name)
        text += f.read()
        print(name, how, text[:300002] == b"a" * 150000 + b"\n" + b"b" * 150000 + b"\n", b"ValueError: no" in text, p.wait())
    p, f, text = start("end", name)
    f.close()
    print(name, "reader gone", ends(p.pid), p.wait())
    # nobody reads: it waits, without using the processor, until a signal comes
    for number in signal.SIGTERM, signal.SIGINT:
        p, f, text = start("end", name)
        before = used(p.pid)
        time.sleep(.6)
        after = used(p.pid)
        print(name, "nobody reads", None not in (before, after) and after - before < .3, end=" ")
        p.send_signal(number)
        print(ends(p.pid), p.wait())
p, f, text = start("handler")
p.send_signal(signal.SIGTERM)
print("a handler's exit", ends(p.pid), p.wait())
# the parent, which was the reader, is killed
middle = subprocess.Popen([sys.executable, "-c", f'''import subprocess, sys, time
p = subprocess.Popen([sys.executable, "-c", {PROG!r}, "end", "stderr"], stderr=subprocess.PIPE)
print(p.pid, flush=True); p.stderr.read(1); print("reads", flush=True); time.sleep(60)
'''], stdout=PIPE, text=True)
pid = int(middle.stdout.readline())
middle.stdout.readline()
time.sleep(.3)
middle.kill()
print("parent killed", middle.wait(), ends(pid))
# stdout is a socket, with another thread: also under a policy, which refuses the program sockets of its own
PRINTS = '''import threading, time
threading.Thread(target=time.sleep, args=(60,), daemon=True).start()
print("x" * 300000)
'''
for policy in {}, {"DSH_POLICY": os.path.join(os.path.dirname(os.path.abspath(__file__)), "policy_open.lua")}:
    ours, its = socket.socketpair()
    p = subprocess.Popen([sys.executable, "-c", PRINTS], stdout=its, env={**os.environ, **policy})
    its.close()
    n = 0
    while data := ours.recv(65536): n += len(data)
    print("socket", *policy, n, p.wait())
