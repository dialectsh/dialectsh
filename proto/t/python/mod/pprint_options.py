# SPDX-License-Identifier: MIT
import pprint

print(pprint.pformat(object=[123456, -1234], underscore_numbers=True))
for opts in ({'width': 0}, {'depth': 0}, {'indent': -1}):
    try:
        pprint.PrettyPrinter(**opts)
    except ValueError:
        print('invalid')
