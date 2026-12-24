# SPDX-License-Identifier: MIT
# signals reach the main thread, whatever it waits for, and the other threads go on
import signal, subprocess, sys, time

HEAD = """
import os, queue, signal, socket, subprocess, sys, threading, time
ticks = []
def tick():
    while True: ticks.append(1); time.sleep(.01)
threading.Thread(target=tick, daemon=True).start()
def handler(n, frame): print("handler", n, flush=True); raise TimeoutError("stopped")
signal.signal(signal.SIGTERM, handler)
signal.signal(signal.SIGINT, signal.default_int_handler)  # (ignored in what a shell starts with &)
print("ready", flush=True)
try: WAIT
except (TimeoutError, KeyboardInterrupt) as e: print(type(e).__name__, e, len(ticks) > 1)
"""
WAITS = {
    "sleep": "time.sleep(9)",
    "event": "threading.Event().wait()",
    "queue": "queue.Queue().get()",
    "join": "threading.enumerate()[1].join()",
    "child": "subprocess.run(['sleep', '9'])",
    "read": "os.read(os.pipe()[0], 1)",
    "accept": "socket.create_server(('127.0.0.1', 0)).accept()",
    "write": "ends = os.pipe(); os.fdopen(ends[1], 'wb').write(b'x' * 200000)",
}
for name, wait in WAITS.items():
    # (an interrupt that may be the whole group's waits for the child, as a shell's: not compared)
    for sig in (signal.SIGTERM, signal.SIGINT)[:1 if name == "child" else 2]:
        p = subprocess.Popen([sys.executable, "-c", HEAD.replace("WAIT", wait)], stdout=subprocess.PIPE, text=True)
        p.stdout.readline()
        time.sleep(.15)
        start = time.time()
        p.send_signal(sig)
        out = p.communicate(timeout=30)[0]
        print(name, repr(out), p.returncode, time.time() - start < 5)
