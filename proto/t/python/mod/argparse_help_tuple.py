# SPDX-License-Identifier: MIT
import argparse

p = argparse.ArgumentParser(prog="pair")
p.add_argument("coords", nargs=2, metavar=("X", "Y"), help="position")
print(p.format_help(), end="")
