# SPDX-License-Identifier: MIT
from typing import ForwardRef, List

for expr in ('', 'bad[', '1+'):
    try:
        List[expr]
    except SyntaxError:
        print('invalid')
ref = ForwardRef('Record', module='schema')
print(ref, len({ref, ForwardRef('Record')}))
print(ref | int)
