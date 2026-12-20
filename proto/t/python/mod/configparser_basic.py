# SPDX-License-Identifier: MIT
import configparser as c, io
p=c.ConfigParser()
p.read_string('[DEFAULT]\nx=abc\n[s]\nA: %(x)s!\nb=yes\n')
p.read_dict({'s':{'C':12}})
print(p.sections(),p.options('s'),p.items('s'))
print(p['s']['a'],p.getboolean('s','B'),p.getint('s','c'),p.get('z','x',fallback=False))
f=io.StringIO()
p.write(f,space_around_delimiters=[])
print(repr(f.getvalue()))
q=c.ConfigParser(interpolation=c.ExtendedInterpolation())
q.read_dict({'a':{'b':2},'c':{'d':'$'+'{a:b}$$'}})
print(q.get('c','d'))
try: q.get('c','no')
except c.NoOptionError as e: print(e)
print('s' in p,'A' in p['s'],list(p['s'].items()))
print(p.items('s',True))
try:
    p.read_string('[s]\na = a\nA = b\n')
except c.DuplicateOptionError as e:
    print(e.section,e.option)
