#!/usr/bin/python3 -I
# SPDX-License-Identifier: MIT
"""promptint.py DIRECTORY: the shells sh and bash of DIRECTORY at a prompt, and INT at any moment (t/exitjobs.sh runs it).

A line "ok NAME" or "BAD NAME what" for each case. As in bash, an INT ends what a line runs, and never the shell."""
import os
import pty
import select
import signal
import subprocess
import sys
import tempfile
import time

# the terminal is the program's in front, all the time
OWNER = """import os, time
f = os.open("/dev/tty", os.O_RDWR); n = 0
print("in" + "front", flush=True); open("up", "w").close()
for _ in range(60): n += os.tcgetpgrp(f) != os.getpgrp(); time.sleep(0.02)
print("lost" if n else "ke" + "pt", flush=True)
"""


class Shell:
    def __init__(self, path, start="", ps1="P> ", command="", term="dumb"):
        self.dir = tempfile.mkdtemp(dir=".")
        with open(self.dir + "/start", "w") as f:
            f.write(start)
        with open(self.dir + "/owner.py", "w") as f:
            f.write(OWNER)
        argv = [path, "-i"] if path.endswith("/sh") else [path, "--noprofile", "--rcfile", "start", "-i"] if start else [
            path, "--noprofile", "--norc", "-i"]
        env = {"PATH": "/usr/bin:/bin", "HOME": "/", "HISTFILE": "/dev/null", "TERM": term, "PS1": ps1,
               "PROMPT_COMMAND": command, "ENV": "./start", "SH": path}
        self.pid, self.fd = pty.fork()
        if not self.pid:
            for s in (signal.SIGHUP, signal.SIGINT, signal.SIGQUIT, signal.SIGTERM):
                signal.signal(s, signal.SIG_DFL)
            os.chdir(self.dir)
            os.execve(path, argv, env)
        self.seen = b""

    def read(self, limit, what=b"\0"):
        end = time.time() + limit
        while what not in self.seen and time.time() < end:
            if select.select([self.fd], [], [], max(0, end - time.time()))[0]:
                try:
                    self.seen += os.read(self.fd, 65536)
                except OSError:
                    break
        return what in self.seen

    def type(self, text):
        try:
            os.write(self.fd, text)
        except OSError:
            pass

    def alive(self):
        """Does it take a line? Else what it said last."""
        for _ in range(20):
            self.type(b"\necho al''ive $?\n")
            if self.read(1, b"alive "):
                return ""
        return repr(self.seen[-100:])

    def end(self):
        os.close(self.fd)
        os.kill(self.pid, signal.SIGKILL)
        os.waitpid(self.pid, 0)


def flood(path):
    """Hundreds of INTs, so that some come between two lines, in a prompt's substitution, after a syntax error."""
    for _ in range(3):
        s = Shell(path, ps1="$(:)P> ", command="y=$(:)")
        s.read(60, b"P> ")
        for i in range(400):
            if i % 8 == 0:
                s.type(b"x=1; for ) y\nx=$(:)\nif ; then\n:\n")
            os.kill(s.pid, signal.SIGINT)
            s.read(0.003)
        s.read(0.3)
        s.seen = b""
        bad = s.alive()
        s.end()
        if bad:
            return bad
    return ""


def startfile(path):
    """Ctrl-C while the start-up file runs ends that; the prompt comes."""
    s = Shell(path, start="echo st''arted\n/bin/sleep 60\necho no\n")
    if not s.read(60, b"started"):
        return "no start: %r" % s.seen
    time.sleep(0.2)
    s.type(b"\x03")
    bad = s.alive()
    s.end()
    return bad or ("" if b"alive 130" in s.seen else repr(s.seen))


def nested(path):
    """A shell that comes to its prompt in the background does not take the terminal from the program in front."""
    s = Shell(path)
    s.read(60, b"P> ")
    s.type(b"PS1='I> ' $SH --norc --noprofile -i\n")
    s.read(60, b"I> ")
    # (its own job wakes it, when the program surely has the terminal)
    s.type(b"(while [ ! -e up ]; do /bin/sleep 0.05; done; /bin/sleep 0.2; kill -CONT $$) & kill -STOP $$\n")
    s.read(20, b"Stopped")
    s.type(b"python3 -I owner.py\n")
    s.read(20, b"infront")
    s.read(20, b"kept")
    s.end()
    return "" if b"kept" in s.seen else repr(s.seen[-200:])


def interrupted(path, *lines, count=1):
    """Lines typed, and Ctrl-C: the last thing that runs ends, the shell goes on; with and without the line editor."""
    for term in "dumb", "xterm":
        s = Shell(path, term=term)
        s.read(60, b"P> ")
        for line in lines:
            s.type(line + b"\n")
            s.read(0.4)
        for _ in range(count):
            s.type(b"\x03")
            s.read(0.4)
        s.seen = b""
        s.type(b"echo al''ive\n")
        s.read(5, b"alive\r")
        s.end()
        if b"alive\r" not in s.seen:
            return "%s: %r" % (term, s.seen[-100:])
    return ""


LOOP = b"while :; do :; done"


def selfreset(path):
    """A trap on INT that takes itself back and goes on: the next Ctrl-C ends it."""
    return interrupted(path, b"trap 'trap - INT; " + LOOP + b"' INT", count=2) or interrupted(
        path, b"trap 'trap - INT; /bin/sleep 30; echo x' INT", count=2)


def reset(path):
    """After trap - INT a Ctrl-C ends the line as before the trap."""
    return interrupted(path, b"trap : INT", b"trap - INT", LOOP) or interrupted(path, b"trap - INT", b"( " + LOOP + b" )")


def piped(path):
    """Without a terminal, its lines from a pipe: an INT ends the line."""
    p = subprocess.Popen([path, "--noprofile", "--norc", "-i"], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                         stderr=subprocess.DEVNULL, env={"PATH": "/usr/bin:/bin", "HOME": "/", "HISTFILE": "/dev/null"},
                         preexec_fn=lambda: signal.signal(signal.SIGINT, signal.SIG_DFL), bufsize=0)
    p.stdin.write(b"echo up; " + LOOP + b"\n")
    said = p.stdout.readline()
    time.sleep(0.2)
    p.send_signal(signal.SIGINT)
    try:
        said += p.communicate(b"echo on\n", timeout=20)[0]
    except subprocess.TimeoutExpired:
        p.kill()
    return "" if (said, p.returncode) == (b"up\non\n", 0) else repr((said, p.returncode))


for name, case, shells in (("INT at any moment", flood, "bash sh"), ("Ctrl-C in the start-up file", startfile, "bash sh"),
                           ("a trap on INT that resets itself", selfreset, "bash sh"),
                           ("Ctrl-C after trap - INT", reset, "bash sh"), ("INT, lines from a pipe", piped, "bash"),
                           ("a nested shell in the background", nested, "bash")):
    for sh in shells.split():
        why = case(os.path.join(os.path.abspath(sys.argv[1]), sh))
        print("BAD" if why else "ok", "%s, %s" % (name, sh), why, flush=True)
