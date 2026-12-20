# SPDX-License-Identifier: MIT
import re

for pattern in ['(', ')', '[', '[^]', '[b-a]', r'[a-\d]', '*a', 'a**', 'a{3,2}', 'a\n(',
                '(?P<x>.)(?P<x>.)', '(?P=bad)', '(?P<1>a)', '(?P<>x)', '(?P<name',
                '(?q)', '(?i', '(?i-i:a)', 'x(?i)', '(?<=a+)b', '(?<!ab|a)', '(?(2)a|b)',
                '(?(0)a)', '(a)(?(1)a|b|c)', r'\1', r'(a\1)', r'\x1', r'\400', r'\q', '\\', b'(']:
    try:
        re.compile(pattern)
    except re.error as e:
        print(type(e).__name__, str(e), e.msg, repr(e.pattern), e.pos, e.lineno, e.colno)

for repl in [r'\2', r'\g<2>', r'\q', r'\g<>', r'\g<bad>', r'\g', '\\']:
    try:
        re.sub('(x)', repl, 'x')
    except Exception as e:
        print(type(e).__name__, str(e))

for pattern, flags in [('a', re.U | re.A), (b'a', re.U), ('a', re.L), ('a{4294967295}', 0)]:
    try:
        re.compile(pattern, flags)
    except Exception as e:
        print(type(e).__name__, str(e))
