# SPDX-License-Identifier: MIT
import re

re.purge()
p = re.compile(r'(?P<key>\w+)(?:=(?P<value>\d+))?', re.I | re.M)
print(p, p.pattern, p.flags, p.groups, p.groupindex, dict(p.groupindex), repr(p.groupindex))
print(p is re.compile(p), p is re.compile(p.pattern, re.I | re.M), len(re._cache))
print(re.I, re.I | re.A, re.NOFLAG, (re.S | re.X).name, int(re.I), isinstance(re.A, int))
s = '@α=123 xyz!'
for m in p.finditer(s, 1, endpos=9):
    print(m, m[0], m['key'], m.group(0, 'key', 2), m.groups(False), m.groupdict(default='?'))
    print(m.regs, m.span(), m.start(1), m.end('value'), m.lastindex, m.lastgroup, m.pos, m.endpos, m.string, m.re is p)
    print(m.expand(r'\g<value>:\1:\g<0>'))
print(p.sub(lambda m: m[1].upper(), s, count=1))
print(re.subn(p, r'\2-\1', s))
print(re.split('(-)|(,)', 'a-b,c-d', maxsplit=2))
print(re.escape('[]()+?^$.|*{}-\\ #&~:\t!'), re.escape(b'a\xff +'))
print(re.findall(pattern='a', string='aA', flags=re.I))
print(re.search(p, s).span(), p.fullmatch(s, 1, 6), list(re.finditer('x', s)))
re.purge()
print(len(re._cache))
print(len(p.groupindex), p.groupindex['value'], p.groupindex == {'key': 1, 'value': 2})
try:
    p.groupindex['key'] = 7
except TypeError:
    print('read-only')
first = re.compile('first')
for i in range(512):
    re.compile(str(i))
print(len(re._cache), re.compile('first') is first)
print(re.search('a+b', 'a' * 5000))
print(re.search('a*b', 'aaa!b').span())
print(re.match('(?i)(?P<x>É)(?P=x)', 'éÉ')[0])
print(re.match('(?i)(?P<x>é)(?P=x)', 'éÉ')[0])
