# SPDX-License-Identifier: MIT
import argparse

for required in (False, True):
    parser = argparse.ArgumentParser(prog="demo")
    group = parser.add_mutually_exclusive_group(required=required)
    group.add_argument("-a")
    group.add_argument("paths", nargs="*")
    print(parser.format_usage().strip())
    parser.add_argument("-b")
    print(parser.format_usage().strip())
