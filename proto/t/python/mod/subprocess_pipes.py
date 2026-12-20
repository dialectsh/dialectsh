# SPDX-License-Identifier: MIT
import subprocess as s
with s.Popen(["cat"], stdin=s.PIPE, stdout=s.PIPE, text=True) as p:
    print(p.pid > 0, p.poll())
    print(p.stdin.write("word\n"))
    p.stdin.close()
    print(p.stdout.readline().strip(), p.wait(), p.returncode)
print(p.stdout.closed)
with s.Popen("cat; echo err >&2", shell=True, stdin=s.PIPE, stdout=s.PIPE, stderr=s.STDOUT) as p:
    print(p.communicate(b"in"))
data = b"abc" * 100000
r = s.run(["sh", "-c", "cat >&2; printf done"], capture_output=True, input=data, timeout=5)
print(r.stdout, r.stderr == data)
for kill in [True, False]:
    p = s.Popen(["sleep", "10"], stdout=s.PIPE)
    try:
        p.communicate(timeout=0.01)
    except s.TimeoutExpired as e:
        print(e.cmd, e.timeout, e.output, e.stderr)
    finally:
        if kill:
            p.kill()
        else:
            p.terminate()
        print(p.communicate(), p.returncode)
try:
    s.run(["sleep", "10"], timeout=0.01)
except s.TimeoutExpired:
    print("timeout")
with s.Popen(["cat"], stdin=s.PIPE, stdout=s.PIPE, encoding="latin-1") as p:
    print(p.stdin.write("café"))
    p.stdin.close()
    print(p.stdout.read())
with s.Popen(["sleep", "10"]) as p:
    try:
        p.wait(timeout=0)
    except s.TimeoutExpired as e:
        print(e.cmd, e.timeout, p.poll())
    finally:
        p.terminate()
    print(p.wait())
