# SPDX-License-Identifier: MIT
from dataclasses import dataclass, field, fields, astuple, asdict, is_dataclass

data = {}
@dataclass
class Record:
    x: int = field(metadata=data)

data['doc'] = 'number'
view = fields(Record)[0].metadata
print(view['doc'])
try:
    view['doc'] = 'other'
except TypeError:
    print('read only')
for convert in (astuple, asdict):
    try:
        convert(Record)
    except TypeError as e:
        print(e)
    print(convert(obj=Record(1)))
class Proxy:
    def __getattr__(self, name):
        return True
print(is_dataclass(Proxy()))
class Values(list):
    pass
try:
    @dataclass
    class Container:
        values: list = Values()
except ValueError:
    print('mutable')
