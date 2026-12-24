# SPDX-License-Identifier: MIT
# Source that is long but flat compiles and runs: elif chains, sums, call chains, Boolean and comparison chains,
# and a body of many statements.
ns = {}
branches = "".join(f" elif x == {i}: return {i * 2}\n" for i in range(1, 3500))
exec("def f(x):\n if x == 0: return 'a'\n" + branches + " else: return 'none'\n", ns)
print([ns["f"](i) for i in (0, 1, 2500, 3499, 3500)])
branches = "".join(f"  elif i == {i}: r.append({i * 2})\n" for i in range(1, 3100))
exec("def g(x):\n r = []\n for i in x:\n  if i == 0: continue\n" + branches + "  else: break\n return r\n", ns)
print(ns["g"]([0, 1, 2, 3099, 3100, 5]))
print(eval("+".join(["1"] * 5000)))


class Chain:
    n = 0

    def __call__(self):
        Chain.n += 1
        return self

    def add(self, x):
        Chain.n += x
        return self


c = Chain()
eval("c" + "()" * 5000)
eval("c" + ".add(1)" * 4000)
print(Chain.n)
print(eval(" and ".join(["1"] * 9999 + ["7"])), eval("<".join(map(str, range(9000)))), eval("not " * 4001 + "1"))
exec("d = lambda f: f\n" + "@d\n" * 5000 + "def h(): return 3\n", ns)
print(ns["h"]())
exec("n = 0\n" + "n = max(n, abs(n)) + 1\n" * 7000, ns)
print(ns["n"])
for source in ("+".join(["1"] * 20000), "x" + "()" * 20000):
    try:
        compile(source, "f", "exec")
    except RecursionError as e:
        print(e)
