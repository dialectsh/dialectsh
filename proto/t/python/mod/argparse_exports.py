# SPDX-License-Identifier: MIT
import argparse
from argparse import *

print(sorted(argparse.__all__))
print(all(globals()[name] is getattr(argparse, name) for name in argparse.__all__))
