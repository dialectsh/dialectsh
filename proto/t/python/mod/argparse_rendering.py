# SPDX-License-Identifier: MIT
import argparse
import os

os.environ["COLUMNS"] = "80"
parser = argparse.ArgumentParser(prog="p" * 60, formatter_class=argparse.MetavarTypeHelpFormatter)
parser.add_argument("-i", type=int)
parser.add_argument("value", type=float)
print(parser.format_help())
raw = argparse.ArgumentParser(prog="tool", description="two\n  lines\n",
                              formatter_class=argparse.RawDescriptionHelpFormatter)
print(raw.format_help())
