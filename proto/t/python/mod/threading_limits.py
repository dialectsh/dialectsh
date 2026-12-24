# SPDX-License-Identifier: MIT
# Time limits of a child hold once, also when the program has threads; the pipe's descriptor is a descriptor of os
import concurrent.futures, os, select, subprocess, threading, time


def limited(seconds, timeout, **more):
    for _ in range(5):  # (a busy machine can be late once, not each time)
        start = time.time()
        try:
            subprocess.run(["sleep", str(seconds)], timeout=timeout, **more)
            return "ended"
        except subprocess.TimeoutExpired as e:
            took = time.time() - start
            if took < timeout * 1.7:
                return e.timeout, "in time" if took >= timeout else took
    return took


stop = threading.Event()
print("no thread", limited(3, .5, capture_output=True), limited(3, .5))
parked = threading.Thread(target=stop.wait)
parked.start()
print("a thread", limited(3, .5, capture_output=True), limited(3, .5), limited(.1, 5, capture_output=True))
with concurrent.futures.ThreadPoolExecutor(4) as pool:
    print(set(pool.map(lambda n: limited(3, .5, capture_output=True), range(4))))
p = subprocess.Popen(["sh", "-c", "sleep .2; echo out; sleep 3"], stdout=subprocess.PIPE)
try:
    p.communicate(timeout=.6)
except subprocess.TimeoutExpired as e:
    print(e.output)
p.kill()
print(p.communicate(), p.returncode)

p = subprocess.Popen(["sh", "-c", "sleep .1; echo one; read x; echo $x"], stdin=subprocess.PIPE, stdout=subprocess.PIPE)
print(select.select([p.stdout], [], [], .01)[0], select.select([p.stdout], [], [], 5)[0] == [p.stdout])
print(os.read(p.stdout.fileno(), 100), os.write(p.stdin.fileno(), b"two\n"), os.read(p.stdout.fileno(), 100))
p.stdin.close()
fd = p.stdout.fileno()
p.stdout.close()
try:
    os.read(fd, 1)
except OSError as e:
    print(e)
print(p.wait())
stop.set()
