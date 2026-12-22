# SPDX-License-Identifier: MIT
import argparse

p = argparse.ArgumentParser(prog="app")
group = p.add_mutually_exclusive_group()
for name, kwargs in (("x", {}), ("-y", {"required": True})):
    try:
        group.add_argument(name, **kwargs)
    except ValueError as exc:
        print(exc)
try:
    p.add_mutually_exclusive_group(title="output")
except TypeError:
    print("bad option")
group.add_argument("--ok", action="store_true")
print(p.parse_args([]))
