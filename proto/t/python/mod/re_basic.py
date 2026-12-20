# SPDX-License-Identifier: MIT
import re

patterns = [
    r'', r'.', r'(?s).+', r'(?m)^.*$', r'\A.*\Z', r'\b', r'\B', r'\b\w+\b',
    r'\d+|\s+|\W+', r'(?a)\w+', r'(?i)[a-z]+', r'(?i)σ|ß|é', r'(?a:i)(?u:\w*)',
    r'[\D_]+', r'[^a-z0-9]+', r'[]a-]', r'[\b\t\x61-\x7a]', r'\141|\u0130',
    r'a*', r'a*?', r'.*?', r'a{,2}', r'a{2,}?', r'a{1,3}+a', r'(\w+?)\1',
    r'(a|aa)b', r'(?>a|aa)b', r'a++a', r'(a)?(b*)', r'((a)|(b))+', r'(|a)b?',
    r'(?P<x>\w)(?P=x)', r'(?i)(a)\1', r'(a)?(?(1)b|a)', r'(a)?(?(1)b)',
    r'(?=(..))', r'(?!ab).', r'(?<=(a|b))\w', r'(?<!ab)a', r'(?=(a+))a\1',
    r'(?:(a)|(b))*?a', r'(?:a?)*', r'(?:a?)*+a', r'(?:(a*)*)b', r'(?i:a)(?-i:b)',
    '(?x) a # comment\n [ab] +', r'(?#hi)a\ ', r'(a|b){1,2}?(b|a)', r'(?m)$',
]
for pattern in patterns:
    p = re.compile(pattern)
    for s in ['', 'a', 'aaababa', 'AB aaAa', 'ab\nba\n', 'İıſKéÉςσẞ', '中 ١٢\u00a0_\t1!']:
        print(pattern, repr(s), p.findall(s), p.split(s, maxsplit=3), p.subn(r'<\g<0>>', s))
        print([(m.span(), m.groups(), m.lastindex) for m in p.finditer(s)])
        print(bool(p.match(s)), bool(p.fullmatch(s)))

for pattern in [rb'\w+', rb'(?i)[a-z]+', rb'(\xff)?(a)', rb'(?a)\W', rb'\s+', rb'[\x80-\xff]']:
    s = b'a\xffa B\x1c\t'
    print(re.compile(pattern).flags, re.findall(pattern,s), re.sub(pattern,rb'[\g<0>]',s), re.split(pattern,s))
