# SPDX-License-Identifier: MIT
from __future__ import annotations, division
from __future__ import barry_as_FLUFL as feature
import __future__

print(1 <> 2, f"{3 <> 3}", eval("1 <> 2"))
def check(value: Missing) -> Later:
    return eval("value <> None")

print(check(None), check.__annotations__, hex(check.__code__.co_flags))
print(feature is __future__.barry_as_FLUFL, __future__.all_feature_names)
for name in __future__.all_feature_names:
    item = getattr(__future__, name)
    code = compile("pass", "flags", "exec", item.compiler_flag, True)
    print(item, code.co_flags)
for expression, inherit in [("1 <> 2", True), ("1 != 2", True), ("1 <> 2", False), ("1 != 2", False)]:
    try:
        code = compile(expression, "expr", "eval", dont_inherit=not inherit)
        print(eval(code), code.co_flags)
    except SyntaxError:
        print("rejected")
