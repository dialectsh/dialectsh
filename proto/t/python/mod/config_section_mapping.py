# SPDX-License-Identifier: MIT
import configparser

p = configparser.ConfigParser({'A': '1'})
p.read_string('[s]\nB=2\n[t]')
print(p['s'].keys() == {'a', 'b'})
print(p.popitem()[0], p.popitem()[0], list(p))
try:
    p.popitem()
except KeyError:
    print('empty')
