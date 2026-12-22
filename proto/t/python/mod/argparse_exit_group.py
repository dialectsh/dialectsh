# SPDX-License-Identifier: MIT
import argparse, sys
p = argparse.ArgumentParser()
group = p.add_mutually_exclusive_group(required=True)
group.add_argument('--flag', action='store_true')
print(group.required, p.parse_intermixed_args(['--flag']))
old = sys.exit
try:
    sys.exit = lambda code: print('exit', code)
    p.exit(4)
finally:
    sys.exit = old
