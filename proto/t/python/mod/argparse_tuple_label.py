# SPDX-License-Identifier: MIT
import argparse
p = argparse.ArgumentParser()
a = p.add_argument('pair', nargs=2, metavar=('A', 'B'))
print(str(argparse.ArgumentError(a, 'invalid')))
