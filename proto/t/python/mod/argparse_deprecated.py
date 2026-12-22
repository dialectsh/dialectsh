# SPDX-License-Identifier: MIT
import argparse, contextlib, io

p = argparse.ArgumentParser(prog="app")
p.add_argument("-v", action="count", deprecated=1)
p.add_argument("item", deprecated=True)
p.add_subparsers().add_parser("old", aliases=["o"], deprecated=True)
with contextlib.redirect_stderr(io.StringIO()) as err:
    p.parse_args(["-vv", "data", "o"])
print(err.getvalue(), end="")
