# SPDX-License-Identifier: MIT
from configparser import ConfigParser, ParsingError

p = ConfigParser()
p.read_file(['[one]', 'item=value'])
print(p['one']['item'])
try:
    p.read_file(['[two]\n', 'bad\n', 'other'], source='demo')
except ParsingError as e:
    print(e.args, e.errors)
