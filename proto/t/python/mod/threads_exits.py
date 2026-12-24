# SPDX-License-Identifier: MIT
# programs that end while threads run: what is printed, the status, and how long it takes
import subprocess, sys, time

PROGRAMS = {
    "waits for a thread": """
def late():
    time.sleep(.2); print("late")
threading.Thread(target=late).start(); print("main ends")""",
    "leaves a daemon": """
def ever():
    while True: time.sleep(.01)
threading.Thread(target=ever, daemon=True).start(); print("main ends")""",
    "exits with a status": """
threading.Thread(target=lambda: (time.sleep(.2), print("late"))).start(); sys.exit(5)""",
    "exits in a thread": """
t = threading.Thread(target=lambda: sys.exit(6)); t.start(); t.join(); print("main goes on")""",
    "an exception": """
threading.Thread(target=lambda: (time.sleep(.2), print("late"))).start(); raise KeyError(1)""",
    "atexit": """
import atexit
atexit.register(print, "atexit"); threading.Thread(target=lambda: (time.sleep(.2), print("late"))).start()""",
    "a daemon in a child's wait": """
import subprocess
threading.Thread(target=subprocess.run, args=(["sleep", "15"],), kwargs={"stdout": -3, "stderr": -3}, daemon=True).start(); time.sleep(.1); print("main ends")""",
    "a daemon in a read": """
r, w = os.pipe()
threading.Thread(target=os.read, args=(r, 1), daemon=True).start(); time.sleep(.1); print("main ends")""",
}
for name, program in PROGRAMS.items():
    start = time.time()
    p = subprocess.run([sys.executable, "-c", "import os, sys, threading, time" + program], stdout=subprocess.PIPE,
                       stderr=subprocess.PIPE, text=True, timeout=14)
    last = p.stderr.strip().split("\n")[-1]
    print(name, repr(p.stdout), p.returncode, last, time.time() - start < 5)
