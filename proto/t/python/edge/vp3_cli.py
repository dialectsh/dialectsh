# SPDX-License-Identifier: MIT
import os
import subprocess
import sys


def run(*opts, script="pass", digits="720"):
    env = dict(os.environ, PYTHONINTMAXSTRDIGITS=digits, PYTHONPATH="/srv/probe")
    child = subprocess.run([sys.executable, *opts, "-c", script],
                           env=env, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    print(child.returncode, child.stdout.strip(), b"invalid limit" in child.stderr)


probe = """
import sys
print(sys.flags.int_max_str_digits, sys.get_int_max_str_digits(),
      sys.flags.ignore_environment, '/srv/probe' in sys.path, sys._xoptions)
"""
run(script=probe)
run("-E", script=probe, digits="bad")
run("-X", "int_max_str_digits=639")
run("-Xint_max_str_digits=0", script=probe)
run("-E", "-X", "int_max_str_digits=640", "-Xint_max_str_digits=641", script=probe)
run("-X", "int_max_str_digits=640", script="x=" + "1" * 641)

sys.set_int_max_str_digits(640)
for source in ["1" * 641, "f'{" + "2" * 641 + "}'"]:
    try:
        compile(source, "unit", "eval")
    except SyntaxError:
        print("too many digits")
sys.set_int_max_str_digits(0)
print(len(str(eval("3" * 4400))))
