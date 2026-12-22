# SPDX-License-Identifier: MIT
import ast


for source in (
    "x = a ** 2 + 3",
    "if a and not b: print(a, flag=False)",
    "for x, *y in z: del a[x]",
    "class C: pass",
    "def f(a: str, /, b=2, *, c=None, **kw): return a[b:c]",
    "async def f(): await work()",
    "from pathlib import Path as P",
    "[x for x in A if x!=None]",
    "d = {**m, 'k': b'x'}",
    "result = f'{value!r}'",
    "try: pass\nexcept Exception as exc: raise",
    "match x:\n case True: pass\n case _: pass",
    "type Pair[T] = tuple[T, T]",
):
    print(ast.dump(ast.parse(source)))
tree = compile("x+1", "<test>", "eval", ast.PyCF_ONLY_AST)
print(isinstance(tree.body, ast.BinOp), tree.body.left.id, tree.body.right.value)
print([type(node).__name__ for node in ast.walk(tree)])
print([key for key, value in ast.iter_fields(tree.body)])
print(ast.dump(ast.Expression(ast.Constant(False))))
for expr in ("(" * 1000, "x" + "+1" * 20000):
    try:
        ast.parse(expr)
    except (SyntaxError, RecursionError) as err:
        print(type(err).__name__)
