# SPDX-License-Identifier: MIT
import configparser as cp
p = cp.RawConfigParser(defaults={'Flag': True, 'port': 80})
p.add_section('web')
p.set('web', 'Flag', False)
items = [1, 2]
p.set('web', 'items', items)
print(p['web']['flag'], p.get('web', 'items') is items, type(p.get('web', 'port')))
try:
    cp.RawConfigParser(defaults={1: 'one'})
except AttributeError:
    print('invalid option')
