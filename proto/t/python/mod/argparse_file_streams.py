# SPDX-License-Identifier: MIT
import argparse
import sys
from unittest.mock import patch

for mode, stream in [('rb', sys.stdin.buffer), ('wb', sys.stdout.buffer), ('x', sys.stdout)]:
    f = argparse.FileType(mode)
    print(f, f('-') is stream)
f = argparse.FileType('w', 1, encoding='ascii', errors='ignore')
print(f)
with patch('builtins.open') as op:
    f('report')
    print(op.call_args.args)
try:
    argparse.ArgumentParser().add_argument('f', type=argparse.FileType)
except ValueError:
    print('needs instance')
