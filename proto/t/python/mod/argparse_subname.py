# SPDX-License-Identifier: MIT
import argparse
p = argparse.ArgumentParser(prog="cli")
p.add_subparsers(dest="cmd").add_parser(name="go")
print(p.parse_args(["go"]).cmd)
p = argparse.ArgumentParser(prog="cli")
p.add_argument("file", metavar=("PATH",))
print("PATH" in p.format_help())
subs = p.add_subparsers()
subs.add_parser("run", aliases=["r"], help="start")
try:
    subs.add_parser("r")
except argparse.ArgumentError:
    print("duplicate")
