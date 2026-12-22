# SPDX-License-Identifier: MIT
import configparser as c
p = c.ConfigParser()
p.optionxform = str
p.read_string('[test]\nWord=one\nword=%(unknown)s')
print(p['test']['Word'])
for section, key in [('missing','x'), ('test','word'), ('test', 'bad')]:
    try:
        p.get(section,key)
    except c.Error as e:
        print(type(e).__name__, e.__suppress_context__)
