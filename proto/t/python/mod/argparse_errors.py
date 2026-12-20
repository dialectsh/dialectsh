# SPDX-License-Identifier: MIT
import argparse as a
import os
import sys

os.environ["COLUMNS"] = "80"
p = a.ArgumentParser(prog="demo", exit_on_error=False)
p.add_argument("-n", "--number", type=int, choices=range(3))
p.add_argument("--names", nargs="+")
p.add_argument("--point", nargs=2, metavar=("X", "Y"))
g = p.add_mutually_exclusive_group(required=True)
g.add_argument("--fast", action="store_true")
g.add_argument("--slow", action="store_true")
for cmd in ["", "-n", "-n bad", "-n 4", "--n", "--names", "--point x", "--fast --slow", "--fast --bad"]:
    try:
        p.parse_args(cmd.split())
    except a.ArgumentError as err:
        print(err)
q = a.ArgumentParser(prog="go")
q.add_argument("--flag", action="store_true")
q.add_argument("file")
old = sys.stderr
sys.stderr = sys.stdout
try:
    for cmd in ["", "--flag=no", "a --bad", "a b"]:
        try:
            q.parse_args(cmd.split())
        except SystemExit as err:
            print("status", err.code)
    try:
        q.error("oops")
    except SystemExit as err:
        print("status", err.code)
finally:
    sys.stderr = old

def positive(value):
    if int(value) <= 0:
        raise a.ArgumentTypeError("must be positive")
    return int(value)

r = a.ArgumentParser(prog="check", exit_on_error=False, allow_abbrev=False)
action = r.add_argument("--size", type=positive)
for cmd in ["--size 0", "--si 1", "--size 2"]:
    try:
        print(r.parse_args(cmd.split()))
    except a.ArgumentError as err:
        print(err.argument_name, err.message, err.args[0] is action)
s = r.add_subparsers(dest="cmd", required=True)
s.add_parser("go")
for cmd in [[], ["bad"]]:
    try:
        r.parse_args(cmd)
    except a.ArgumentError as err:
        print(err)
