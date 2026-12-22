# SPDX-License-Identifier: MIT
import argparse

p = argparse.ArgumentParser(prog="empty")
p.add_mutually_exclusive_group()
try:
    p.format_usage()
except ValueError as exc:
    print(type(exc).__name__)
