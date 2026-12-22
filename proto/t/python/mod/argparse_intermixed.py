# SPDX-License-Identifier: MIT
import argparse

p = argparse.ArgumentParser()
p.add_argument('paths', nargs='+')
p.add_argument('--mode')
print(p.parse_intermixed_args('one --mode all two -- -three'.split()))
print(p.parse_known_intermixed_args('one --unknown two'.split()))
p.add_subparsers()
try:
    p.parse_intermixed_args([])
except TypeError as e:
    print(e)
