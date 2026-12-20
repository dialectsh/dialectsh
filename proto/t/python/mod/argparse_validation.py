# SPDX-License-Identifier: MIT
import argparse
p = argparse.ArgumentParser(argument_default=42)
for opts in [dict(action="count", type=int), dict(nargs=2, metavar=("X",)), dict(other=True)]:
    try:
        p.add_argument("--bad", **opts)
    except (TypeError, ValueError) as e:
        print(type(e).__name__)
p.add_argument("--version", action="version", version="a")
print(vars(p.parse_args([])))
