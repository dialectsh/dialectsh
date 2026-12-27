# SPDX-License-Identifier: MIT
# Writes past the file size limit fail with errno 27: SIGXFSZ is ignored from the start, by Python only.
import os, resource, signal, subprocess
limit = resource.getrlimit(resource.RLIMIT_FSIZE)[0]
print(signal.getsignal(signal.SIGXFSZ) == signal.SIG_IGN)
f = open("written", "wb", buffering=0)
def fill():
    try:
        while True:
            f.write(b"x" * 300000)
    except OSError as e:
        print(type(e).__name__, e.errno, os.path.getsize("written") == limit)
fill()
with open("child", "wb") as out:
    print(subprocess.run(["head", "-c", "900000", "/dev/zero"], stdout=out).returncode, os.path.getsize("child") == limit)
signal.signal(signal.SIGXFSZ, lambda n, frame: print("handler", n))
fill()
signal.signal(signal.SIGXFSZ, signal.SIG_IGN)
fill()
