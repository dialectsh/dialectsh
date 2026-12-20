# SPDX-License-Identifier: MIT
import subprocess as s
import os
print(s.run(["printf", "%s", "a b"], capture_output=True))
print(s.run("printf 'a\\r\\nb'; printf error >&2", shell=True, text=True, capture_output=True))
print(s.check_output(["cat"], input="hé", encoding="latin-1"))
print(s.check_output(["sh", "-c", 'printf "%s:%s" "$PWD" "$K"'], cwd="/", env={"K":"ok"}))
print(s.getstatusoutput("echo hello; echo err >&2; exit 7"))
print(s.getoutput("printf 'hi\\n\\n'").splitlines())
print(s.call(["sh","-c","exit 143"]), s.check_call(["echo"], stdout=s.DEVNULL))
print(s.list2cmdline(["x", "", "a b", 'a"b', "c d\\", 'a\\"']))
for check in [True, False]:
    try:
        p = s.run("printf out; printf err >&2; exit 5", check=check, capture_output=True, shell=True)
        p.check_returncode()
    except s.CalledProcessError as e:
        print(str(e), e.cmd, e.returncode, e.output, e.stdout, e.stderr)
try:
    s.run(["/no/such/dsh-program"], cwd="/", stdout=s.PIPE)
except FileNotFoundError as e:
    print(e.errno, e.filename)
name = "process-test-%s" % os.getpid()
try:
    with open(name,"w+") as f:
        s.run(["echo","ok"],stdout=f)
        f.seek(0)
        print(s.check_output(["cat"],stdin=f))
finally:
    os.unlink(name)
print(s.run("kill -TERM $$", shell=True).returncode)
try:
    s.check_output("echo failed; exit 1", shell=True)
except s.CalledProcessError as e:
    print(e.args, e.output, e.stderr)
for options in ({"capture_output": True, "stdout": s.PIPE}, {"input": b"", "stdin": s.PIPE}):
    try:
        s.run(["cat"], **options)
    except ValueError as e:
        print(e)
