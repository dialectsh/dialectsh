# SPDX-License-Identifier: MIT
import marshal
from types import FunctionType


def answer():
    return False


for c in (compile("3 * (7 - 2)", "arith", "eval"),
          compile("pass", "no-op", "exec"),
          compile("\n(0, 'ab', False, ...)", "values", "eval"),
          answer.__code__):
    for version in (2, 4):
        blob = marshal.dumps(c, version)
        copy = marshal.loads(blob)
        print(copy.co_name, copy.co_filename, copy.co_consts, copy.co_code)
        print(list(copy.co_lines()), eval(copy), FunctionType(copy, {})())
        try:
            marshal.loads(blob, allow_code=False)
        except ValueError as exc:
            print(exc)
        try:
            marshal.loads(blob[:-1])
        except EOFError:
            print("truncated")

items = [{"k": 3}]
old = compile("0", "", "eval")
new = old.replace(co_consts=(items,))
print(eval(old), eval(new) is items)
items, code, alias = marshal.loads(marshal.dumps((items, new, new)))
print(code is alias, eval(code) is items, code.co_consts[0] is items)
print(eval(code.replace(co_consts=(False,))))
print(marshal.loads(marshal.dumps(StopIteration)) is StopIteration)
