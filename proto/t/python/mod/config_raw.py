# SPDX-License-Identifier: MIT
import configparser as c
p = c.RawConfigParser()
p.read_string('[test]\na = %(x)s')
print(p.get('test', 'a'), p._dict is dict)
