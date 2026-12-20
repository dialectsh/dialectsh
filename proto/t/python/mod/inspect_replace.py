# SPDX-License-Identifier: MIT
import copy
import inspect

s = inspect.signature(lambda value: None)
p = copy.replace(s.parameters['value'], name='number', annotation=int)
print(s, copy.replace(s, parameters=[p], return_annotation=str))
try:
    p.replace(name=p.empty)
except ValueError:
    print('name required')
