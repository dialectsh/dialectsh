# SPDX-License-Identifier: MIT
import argparse

p = argparse.ArgumentParser(prog="app", conflict_handler="resolve")
old = p.add_argument("-a", "--all", action="store_true")
p.add_argument("-a", type=int)
print(old.option_strings, p.parse_args(["-a", "3", "--all"]))
p.add_argument("--all", action="count")
print(p.format_usage(), end="")
for kwargs in ({"conflict_handler": "keep"}, {"parents": [0]}):
    try:
        argparse.ArgumentParser(**kwargs)
    except Exception as exc:
        print(type(exc).__name__)
