# SPDX-License-Identifier: MIT
# A handler runs while a call waits, and the call goes on. KeyboardInterrupt needs no import of signal.
import hashlib, os, select, signal, socket, subprocess, sys, time

if len(sys.argv) == 1:
    # a suite that runs in the background may have been started with SIGINT ignored: the child is not
    signal.signal(signal.SIGINT, signal.SIG_DFL)
    sys.exit(subprocess.run([sys.executable, "-c", """
import os, subprocess, time
idle, other = os.pipe()
for wait in (lambda: time.sleep(5), lambda: os.read(idle, 1), lambda: subprocess.run(["sleep", "5"])):
    child = subprocess.Popen(["sh", "-c", "sleep 0.2; kill -INT %d" % os.getpid()])
    try:
        wait()
        print("not interrupted")
    except KeyboardInterrupt:
        print("KeyboardInterrupt")
    child.wait()
"""]).returncode or subprocess.run([sys.executable, __file__, "rest"]).returncode)


def later(name, delay=0.1):
    return subprocess.Popen(["sh", "-c", "sleep %s; kill -%s %d" % (delay, name, os.getpid())])


def interrupted(wait):
    child = later("INT")
    try:
        wait()
        print("not interrupted")
    except KeyboardInterrupt:
        print("KeyboardInterrupt")
    child.wait()


idle, other = os.pipe()
signal.signal(signal.SIGINT, signal.default_int_handler)
interrupted(lambda: time.sleep(5))
got = []
signal.signal(signal.SIGUSR1, lambda number, frame: got.append(number))
child = later("USR1")
print(subprocess.run(["sh", "-c", "sleep 0.3; exit 4"]).returncode, len(got))
child = subprocess.Popen(["sh", "-c", "kill -USR1 %d; sleep 0.2; echo out" % os.getpid()], stdout=subprocess.PIPE)
# (the signal may come just before the read waits: its handler then runs after the read, here with the next statement)
out, status = child.stdout.read(), child.wait()
print(out, status, len(got))
later("USR1")
print(select.select([idle], [], [], 0.3), len(got))
poll = select.poll()
poll.register(idle, select.POLLIN)
later("USR1")
print(poll.poll(300), len(got))
server = socket.create_server(("127.0.0.1", 0))
server.settimeout(0.3)
later("USR1")
try:
    server.accept()
except TimeoutError as err:
    print(err, len(got))
got.clear()
# more than a pipe holds: each signal finds the write waiting after a part of it was taken; nothing is lost or doubled
# (read by Python: a head that takes more from the pipe than it prints, as BusyBox's, would lose some)
reader = """
import hashlib, os, subprocess, sys, time
digest = hashlib.md5()
for i in range(6):
    left = 70000
    while left:
        part = os.read(0, left)
        digest.update(part)
        left -= len(part)
    time.sleep(0.03)
    subprocess.run("kill -USR1 " + sys.argv[1], shell=True)  # (the shell's own: not every system has the program)
    time.sleep(0.03)
while part := os.read(0, 65536):
    digest.update(part)
print(digest.hexdigest())
"""
child = subprocess.Popen([sys.executable, "-c", reader, str(os.getpid())], stdin=subprocess.PIPE, stdout=subprocess.PIPE)
data = b"".join(b"%07d\n" % i for i in range(131072))
child.stdin.write(data)
during = len(got)
child.stdin.close()
print(child.stdout.read().decode().strip() == hashlib.md5(data).hexdigest(), child.wait(), during > 1)
