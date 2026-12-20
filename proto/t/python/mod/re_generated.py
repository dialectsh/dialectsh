# SPDX-License-Identifier: MIT
"""Reproducible small patterns, including nullable bodies and ambiguous branches."""
import re

seed = 13

def choose(items):
    global seed
    seed = seed * 48271 % 2147483647
    return items[seed % len(items)]

atoms = ['a', 'b', '.', '[^b]', '(a|ab)', '(b?)', '(?:a|)', '(?>ab|a)', '(?=a)', '(?!b)', r'\w']
counts = ['', '?', '+', '*?', '++', '?+', '{0,2}', '{1,3}?']
for i in range(300):
    pattern = ''.join(choose(atoms) + choose(counts) for _ in range(3))
    text = ''.join(choose('aab!') for _ in range(6))
    p = re.compile(pattern)
    print(pattern, text, p.findall(text), p.sub('X', text), p.split(text))
    print([(m.span(), m.groups(), m.lastindex) for m in p.finditer(text)])
