# SPDX-License-Identifier: MIT
# Only the main thread sets a handler; a timer without one ends the program by SIGALRM
import signal, subprocess, sys, threading
def attempt(n, handler):
    try:
        print(signal.signal(n, handler))
    except ValueError as e:
        print("ValueError", e)
def thread():
    attempt(signal.SIGUSR1, signal.SIG_IGN)
    attempt(9999, None)
    print(signal.getsignal(signal.SIGUSR1) == signal.SIG_DFL, signal.setitimer(signal.ITIMER_REAL, 0))
t = threading.Thread(target=thread)
t.start()
t.join()
attempt(9999, signal.SIG_IGN)
for body in ("time.sleep(5)", "\nwhile time.time() < start + 5: pass",
             "signal.signal(14, lambda *a: None); signal.signal(14, signal.SIG_DFL); time.sleep(5)",
             "signal.signal(14, signal.SIG_IGN); time.sleep(.2); print('ignored')"):
    p = subprocess.run([sys.executable, "-c", "import signal, time; start = time.time(); "
        "signal.setitimer(signal.ITIMER_REAL, .05); " + body], capture_output=True)
    print(p.returncode, p.stdout, p.stderr)
