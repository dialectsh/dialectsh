# SPDX-License-Identifier: MIT
import argparse

p = argparse.ArgumentParser()
group = p.add_subparsers(dest='command')
try:
    p.add_subparsers()
except argparse.ArgumentError as exc:
    print(exc)
group.add_parser('go')
print(p.parse_args(['go']).command)
