# SPDX-License-Identifier: MIT
import argparse, dataclasses, pprint, shlex
from pathlib import Path
print(shlex.split('"a b"', posix=0))
print(pprint.pformat({'z':1, 'a':2}, sort_dicts=0))
print('-h' in argparse.ArgumentParser(add_help=0).format_help())
print(Path('X').match('x', case_sensitive=0))

@dataclasses.dataclass(eq=0, frozen=0)
class Item:
    value: int
    extra: int = dataclasses.field(default=1, repr=0)

item = Item(1)
print(item, item == Item(1))
item.value = 2
print(item)
