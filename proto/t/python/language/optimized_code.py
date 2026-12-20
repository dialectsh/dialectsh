# SPDX-License-Identifier: MIT
src = '''
"module doc"
seen = []
def dbg():
    "function doc"
    assert seen.append("checked") is None
    return __debug__
class C:
    "class doc"
    assert seen.append("class") is None
    active = __debug__
flag = __debug__
'''
for n in [-1, 0, 1, 2]:
    env = {}
    unit = compile(src, "program", "exec", optimize=n)
    exec(unit, env)
    f, cls = env["dbg"], env["C"]
    print(n, env["flag"], f(), cls.active, env["seen"])
    print(env.get("__doc__"), f.__doc__, cls.__doc__)
    print(eval(compile("__debug__", "expression", "eval", optimize=n)))
    try:
        exec(compile("assert False, 'oops'", "assertion", "exec", optimize=n))
    except AssertionError as error:
        print(type(error).__name__, error)

for n in [-2, 3]:
    try:
        compile("pass", "unknown", "exec", optimize=n)
    except ValueError:
        print("bad optimize")

class Option:
    def __bool__(self):
        print("truth")
        return True
    def __index__(self):
        print("index")
        return 2

for value in [None, Option(), [], 1.5, "x", 2**1000]:
    print(compile("x", "a", "eval", dont_inherit=value).co_flags)
for key in ["flags", "optimize"]:
    for n in [2**31, -2**31 - 1, 2**100]:
        try:
            compile("x", "a", "eval", **{key: n})
        except Exception as e:
            print(key, type(e).__name__)
