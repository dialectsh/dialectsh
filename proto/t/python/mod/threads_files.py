# SPDX-License-Identifier: MIT
# threads that write files of their own and one together
import os, tempfile, threading, time

start = time.time()
with tempfile.TemporaryDirectory() as d:
    lock = threading.Lock()
    shared = open(d + "/shared", "w")

    def work(n):
        with open(f"{d}/{n}", "w") as f:
            for i in range(200):
                f.write(f"{n} {i}\n")
                if i % 50 == 0:
                    time.sleep(.001)
                    shared.write(f"{n}:{i}\n")
        with lock, open(d + "/log", "a") as f:
            f.write(f"done {n}\n")

    threads = [threading.Thread(target=work, args=(n,)) for n in range(6)]
    for t in threads:
        t.start()
    for t in threads:
        t.join()
    shared.close()
    for n in range(6):
        with open(f"{d}/{n}") as f:
            print(n, [line.split()[1] for line in f] == [str(i) for i in range(200)])
    print(sorted(open(d + "/shared").read().split()) == sorted(f"{n}:{i}" for n in range(6) for i in range(0, 200, 50)))
    print(sorted(open(d + "/log")), len(os.listdir(d)))
print(time.time() - start < 12)
