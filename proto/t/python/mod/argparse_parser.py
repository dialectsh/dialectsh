# SPDX-License-Identifier: MIT
import argparse

p = argparse.ArgumentParser(prog="app")
p.add_argument("--cmd", nargs=argparse.PARSER, metavar=("NAME",), choices=["go"])
print(p.format_usage(), end="")
print(p.parse_args(["--cmd", "go", "--verbose"]).cmd)
try:
    p.add_argument("--bad", nargs=argparse.PARSER, metavar=("A", "B"))
except ValueError as exc:
    print(exc)
