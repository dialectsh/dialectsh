# SPDX-License-Identifier: MIT
"""Future flags are inherited from executing code, independently of globals."""

source = "def f(arg: Unknown) -> list[Unknown]: return arg"
filename = "example.py"
direct = "from __future__ import annotations\n"
ns = {}
exec(compile(direct + source, filename, "exec"), ns)
print(ns["f"].__annotations__)
flag = ns["annotations"].compiler_flag
explicit = compile(source, filename, "exec", flags=flag, dont_inherit=True)
plain = compile(source, filename, "exec")
exec(explicit, ns)
print(ns["f"].__annotations__)
try:
    exec(plain, ns)
except NameError:
    print("plain")


exec(direct + """
def inherited(plain):
    ns = {}
    exec("item: Missing", ns)
    print(ns['__annotations__'])
    inherited = compile('x: list[Later]', 'inner', 'exec')
    isolated = compile('x: Later', 'inner', 'exec', dont_inherit=True)
    for code in (inherited, isolated, plain):
        env = {}
        try:
            exec(code, env)
            print(env['__annotations__'])
        except NameError:
            print("isolated")
""", ns)
ns["inherited"](plain)

for program in (
    'pass\n' + direct,
    'print("unreachable"); ' + direct,
    "if False:\n    " + direct,
    'def f(): ' + direct,
    'class C:\n    ' + direct,
    'from __future__ import invalid',
    'from __future__ import *',
    'from __future__ import braces',
    direct + 'x: (y := int)',
    direct + 'def f(a: (y := int)): pass',
    direct + 'def f() -> (yield T): pass',
    direct + 'def f():\n    z: (yield from values)',
):
    try:
        compile(program, filename, "exec")
    except SyntaxError as exc:
        print(exc.filename, exc.lineno, exc.msg)
