# SPDX-License-Identifier: MIT
# Every signal that can be handled: a handler, ignored, the default again; sent by another process and raised here.
import os, signal, subprocess, time

got = []


def handler(number, frame):
    got.append(number)


def send(number):
    subprocess.run(["sh", "-c", "kill -%d %d" % (number, os.getpid())])
    limit = time.time() + 5
    while not got and signal.getsignal(number) is handler and time.time() < limit:
        time.sleep(0.01)
    time.sleep(0.01)


names = "HUP QUIT ILL TRAP ABRT BUS FPE USR1 SEGV USR2 PIPE ALRM TERM STKFLT CHLD CONT TSTP TTIN TTOU URG XCPU VTALRM PROF WINCH IO PWR SYS XFSZ"
for name in names.split():
    number = getattr(signal, "SIG" + name)
    first = signal.signal(number, handler)
    line = [name, first in (signal.SIG_DFL, signal.SIG_IGN), signal.getsignal(number) is handler]
    send(number)
    line.append(set(got) == {number})
    got.clear()
    signal.signal(number, signal.SIG_IGN)
    send(number)
    signal.raise_signal(number)
    line += [got == [], int(signal.getsignal(number))]
    signal.signal(number, handler)
    signal.raise_signal(number)
    line += [got == [number], signal.signal(number, signal.SIG_DFL) is handler]
    got.clear()
    print(*line)
for number in (0, 65, -1, signal.SIGKILL, signal.SIGSTOP):
    try:
        signal.signal(number, signal.SIG_IGN)
    except (ValueError, OSError) as err:
        print(number, type(err).__name__, err)
print(int(signal.getsignal(signal.SIGKILL)), signal.SIGCLD == signal.SIGCHLD, signal.SIGPOLL == signal.SIGIO)
for number in (signal.SIGCHLD, signal.SIGWINCH, signal.SIGURG, signal.SIGCONT):
    signal.raise_signal(number)
# What is ignored here is ignored in a child; a handler is not passed on, and SIGPIPE has its default there.
signal.signal(signal.SIGUSR1, signal.SIG_IGN)
signal.signal(signal.SIGUSR2, handler)
print(subprocess.run(["sh", "-c", "kill -USR1 $$; echo alive; kill -USR2 $$; echo no"], capture_output=True))
print(subprocess.run(["sh", "-c", "kill -PIPE $$; echo no"], capture_output=True))
