# SPDX-License-Identifier: MIT
import argparse

parent = argparse.ArgumentParser(add_help=False)
group = parent.add_mutually_exclusive_group(required=True)
group.add_argument('-a', action='store_true')
group.add_argument('-b', action='store_true')
parent.set_defaults(mode='common')
child = argparse.ArgumentParser(parents=[parent], exit_on_error=False)
args = child.parse_args(['-a'])
print(args.a, args.b, args.mode)
for argv in ([], ['-a', '-b']):
    try:
        child.parse_args(argv)
    except argparse.ArgumentError:
        print('invalid')
