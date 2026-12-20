# SPDX-License-Identifier: MIT
for text in ("return 3", "x =", "a=1; if", "x = ("):
    try:
        exec(compile(text, "broken.py", "exec"))
    except SyntaxError as exc:
        print(type(exc).__name__, exc.filename, exc.lineno)
for expr in ("x = 1", "x;", "1; 2", "1\n2", "*[1],"):
    try:
        eval(expr)
    except SyntaxError:
        print("rejected")
try:
    exec("print('unreachable')\nx =")
except SyntaxError:
    print("compiled first")
try:
    eval("len([3])", {"__builtins__": {}})
except NameError:
    print("no len")
print(eval("len([3])", {"__builtins__": {"len": lambda x: 7}}))
try:
    exec(compile("def broken():\n    return 1 // 0\nbroken()", "dynamic.py", "exec"), {})
except ZeroDivisionError as e:
    tb = e.__traceback__.tb_next
    while tb:
        print(tb.tb_frame.f_code.co_filename, tb.tb_lineno, tb.tb_frame.f_code.co_name)
        tb = tb.tb_next
for fn in (lambda: compile("x", "", "invalid"), lambda: eval("x", []), lambda: exec("x", {}, 1)):
    try:
        fn()
    except Exception as exc:
        print(type(exc).__name__)

for fn in (eval, exec):
    target = {}
    try:
        fn("x=", target)
    except SyntaxError:
        print("__builtins__" in target)
exec('def f(): pass\nclass C: pass', target)
print(target["f"].__module__, target["C"].__module__)
