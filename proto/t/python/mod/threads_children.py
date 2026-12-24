# SPDX-License-Identifier: MIT
# children run by several threads: their input, output, status and time limits
import concurrent.futures, subprocess, sys, threading, time


def child(n):
    p = subprocess.run(["sh", "-c", f"read x; sleep 1; echo $x$x; echo e{n} >&2; exit {n}"], input=f"in{n}\n",
                       capture_output=True, text=True)
    return p.returncode, p.stdout, p.stderr


start = time.time()
with concurrent.futures.ThreadPoolExecutor(6) as pool:
    for result in pool.map(child, range(6)):
        print(result)
print("side by side", time.time() - start < 5)

big = b"0123456789abcdef" * 20000
with concurrent.futures.ThreadPoolExecutor(3) as pool:
    print([p.stdout == big for p in pool.map(lambda n: subprocess.run(["cat"], input=big, capture_output=True), range(3))])

started = time.time()
sleeper = subprocess.Popen(["sleep", "9"])
threading.Timer(.2, sleeper.terminate).start()
print(sleeper.wait(), time.time() - started < 5)

ended = []
def wait(p, n):
    p.wait()
    ended.append(n)
threads = [threading.Thread(target=wait, args=(subprocess.Popen(["sleep", str(n / 5)]), n)) for n in (3, 1, 2)]
for t in threads:
    t.start()
for t in threads:
    t.join()
print(ended)
try:
    subprocess.run([sys.executable, "-c", "raise SystemExit(4)"], check=True)
except subprocess.CalledProcessError as e:
    print(e.returncode)
