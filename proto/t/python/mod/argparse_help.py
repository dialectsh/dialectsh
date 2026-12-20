# SPDX-License-Identifier: MIT
import argparse as a
import os

os.environ["COLUMNS"] = "80"
p = a.ArgumentParser(prog="tool", description="Run %(prog)s on a directory.", epilog="See also: files",
                     formatter_class=a.ArgumentDefaultsHelpFormatter)
p.add_argument("root", nargs="?", default=".", help="source")
p.add_argument("-v", "--verbose", action="count", help="increase detail")
p.add_argument("--limit", type=int, choices=[1, 2, 3], help="one of %(choices)s")
p.add_argument("--hidden", help=a.SUPPRESS)
g = p.add_argument_group("output", "Choose an output format.")
m = g.add_mutually_exclusive_group(required=True)
m.add_argument("-j", "--json", action="store_true", help="print json")
m.add_argument("--text", action="store_true", help="plain text")
g.add_argument("--color", action=a.BooleanOptionalAction, help="enable colors when the output is a terminal")
p.add_argument("--version", action="version", version="%(prog)s 1.0")
for arg in ["--help", "--version"]:
    try:
        p.parse_args([arg])
    except SystemExit as e:
        print("exit", e.code)
os.environ["COLUMNS"] = "48"
p.print_usage()
q = a.ArgumentParser(prog="cmd", formatter_class=a.RawDescriptionHelpFormatter, description="one\n  two")
s = q.add_subparsers(dest="command", required=True, title="commands", help="command to run")
run = s.add_parser("run", aliases=["r"], help="run it")
run.add_argument("--file", metavar="PATH", required=True)
run.set_defaults(handler="run")
q.print_help()
print(run.format_usage(), end="")
print(q.parse_args(["r", "--file=f"]))
q = a.ArgumentParser(prog="sync", prefix_chars="+", description="Copy files between directories.")
q.add_argument("+j", "++jobs", type=int, choices=[1, 2, 4], help="number of parallel jobs")
q.add_argument("++pair", nargs=2, metavar=("KEY", "VALUE"))
q.add_argument("paths", nargs="+")
q.print_help()
p = a.ArgumentParser(prog="cli", usage="%(prog)s [args]", formatter_class=a.RawTextHelpFormatter)
p.add_argument("--text", help="first line\n  second line")
p.print_help()
