# SPDX-License-Identifier: MIT
def calc(left, right):
    """two operations"""
    scale = left + right
    return scale * 3


def invoke(container, key):
    container.child.note(key)
    return container.child.get(key)


def output(x):
    print("answer", x, (False, 1, None))
    assert x == type(x)
    return x ** 2


for fn in (calc, invoke, output, lambda: 5):
    code = fn.__code__
    print(code.co_consts, code.co_names)
    print(code.co_code.hex(), list(code.co_lines()))
    print(code.co_consts is code.co_consts, code.co_code is code.co_code)
    print(hasattr(code, "unknown_field"))


import builtins
import sys

print(sys.displayhook is sys.__displayhook__)
exec(compile("12", "<test>", "single"))
print(builtins._)
calls = []
sys.displayhook = calls.append
try:
    exec(compile("None; 7; 'item'", "<test>", "single"))
    print(calls, builtins._)
    del sys.displayhook
    sys.__getattr__ = lambda name: calls.append
    try:
        exec(compile("33", "<test>", "single"))
    except RuntimeError as err:
        print(err)
    print(calls)
finally:
    del sys.__getattr__
    sys.displayhook = sys.__displayhook__

from types import FunctionType

def original(arg):
    return 42

changed = original.__code__.replace(co_name="changed", co_consts=("doc", False))
clone = FunctionType.__new__(FunctionType, changed, {})
print(clone.__doc__, clone.__name__, clone(None), original(None))
print(changed.co_consts, original.__code__.co_consts)
try:
    FunctionType.__new__(FunctionType, changed, object())
except TypeError as exc:
    print(exc)


def split(source):
    namespace, local = {}, {}
    exec(source, namespace, local)
    print(namespace.get("x"), local.get("x"), namespace.get("__doc__"), local.get("__doc__"))


split('"abc"\nx=1\ndef a():\n def b():\n  global x, __doc__\n')
split('"abc"\nx=2')

import dis

unit = compile('"text"\nx=1\ndef f():\n global x\n return 3', "<mod>", "exec")
child = unit.co_consts[2]
print(unit.co_names, unit.co_code.hex(), list(unit.co_lines()))
env = {}
exec(unit, env)
print(child is env["f"].__code__, env["f"]())
for code in (unit, calc, output):
    for instruction in dis.get_instructions(code):
        value = instruction.argval
        if type(value) is type(unit):
            value = value.co_name
        print(instruction.opname, instruction.offset, instruction.arg, value, instruction.line_number)
