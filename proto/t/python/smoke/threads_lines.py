# SPDX-License-Identifier: MIT
# Several threads that read one file get whole lines, also when a line comes in two parts
import subprocess, threading

WRITER = "for i in 1 2 3 4 5 6 7 8 9; do printf abc$i; sleep .01; echo def$i; done"
for text in True, False:
    p = subprocess.Popen(["sh", "-c", WRITER], stdout=subprocess.PIPE, text=text)
    got = []
    threads = [threading.Thread(target=lambda: got.extend(p.stdout)) for _ in range(3)]
    for t in threads:
        t.start()
    for t in threads:
        t.join()
    p.wait()
    print(sorted(line if text else line.decode() for line in got) == [f"abc{i}def{i}\n" for i in range(1, 10)])
