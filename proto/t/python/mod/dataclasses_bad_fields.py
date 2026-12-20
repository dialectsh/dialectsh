# SPDX-License-Identifier: MIT
from dataclasses import make_dataclass

for fields in [['?'], ['def'], ['a', 'a'], [('a',)], [(2, int)], [123]]:
    try:
        make_dataclass('Record', fields)
    except TypeError as exc:
        print(exc)
