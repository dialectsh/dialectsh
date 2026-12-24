# SPDX-License-Identifier: MIT
# ast.literal_eval reads its text with the real parser and refuses everything that is not a literal.
import ast

rows = [
    '007', '08', "9" * 5000, '[1, 2]', '(1, 2)', "'a'", '{3: 4}', '- 1', '+1', '--1', '1+2j', '-1-2j', '1j+1',
    '1+2', '2j-1j', "b'x'", "b'a' b'b'", "'a' 'b'", '{1,2}', 'set()', 'set([])', '{}', '()', '(1,)', '[[],[{}]]',
    'None', 'True', '...', '  1', ' \t[1]', '\n1', '1\n', '1 # c', 'x', 'f()', "f'x'", '[1,', '1 2', '',
    "'\\ud800'", '0x10', '0b11', '1_000', '1.5e3', '1e400', '{**{}}', '{1:2,1:3}', '{[]:1}', '{[]}', 'not True',
    '-True', '1 if 1 else 2', 'lambda: 1', '[x for x in y]', "'a'%1", '1;2', 'a=1', '\x00', "__import__('os')",
    '[*[1]]', "-'a'", "'\xe9'", '1\\\n+2j', '[\n1,\n x]', "(" * 300 + ")" * 300,
]
for row in rows:
    try:
        value = ast.literal_eval(row)
        result = ascii(value) + " " + type(value).__name__
    except (SyntaxError, TypeError) as e:
        result = type(e).__name__
    except ValueError as e:
        result = "ValueError: " + str(e).split(" at 0x")[0]
    print(ascii(row)[:40], "->", result)

number = ast.Constant(1)
nodes = [ast.Constant(5), ast.parse("[1]", mode="eval"), 5, b"1", None, ast.List([number]), ast.Dict([number], []),
         ast.UnaryOp(ast.USub(), ast.Constant(3))]
for node in nodes:
    try:
        print(ast.literal_eval(node))
    except ValueError as e:
        print("ValueError:", str(e).split(" object")[0])
cycle = ast.List([])
cycle.elts.append(cycle)
try:
    ast.literal_eval(cycle)
except RecursionError:
    print("RecursionError")
