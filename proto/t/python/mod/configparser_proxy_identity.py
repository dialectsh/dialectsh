# SPDX-License-Identifier: MIT
import configparser

p = configparser.ConfigParser()
p.add_section('s')
section = p['s']
print(section.parser is p, section.name)
for field in ('parser', 'name'):
    try:
        setattr(section, field, None)
    except AttributeError:
        print(field)
