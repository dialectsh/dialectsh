# SPDX-License-Identifier: MIT
import argparse

p = argparse.ArgumentParser(prog="app", formatter_class=argparse.ArgumentDefaultsHelpFormatter, exit_on_error=False)
p.add_argument("--path", required=True, help="directory")
sub = p.add_subparsers(dest="cmd")
sub.add_parser("read")
sub.required = True
print(p.format_help(), end="")
try:
    p.parse_args(["--path", "."])
except argparse.ArgumentError as exc:
    print(exc)
