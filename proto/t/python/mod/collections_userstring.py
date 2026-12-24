# SPDX-License-Identifier: MIT
# UserString: every method and operator, what it returns, and what it takes for a str.
import copy
from collections import UserString as S


def show(expression):
    try:
        value = eval(expression)
        print(expression, type(value).__name__, value)
    except Exception as error:
        print(expression, type(error).__name__)


s = S("abcab")
for expression in """
s.find(S("b"))
s.rfind(S("b"))
s.index(S("b"))
s.rindex(S("b"))
s.count(S("b"))
s.startswith(S("a"))
s.endswith(S("b"))
s.partition(S("c"))
s.partition("c")
s.split(S("c"))
s.join(["x", "y"])
s.join([S("x")])
s.strip(S("a"))
s.replace(S("a"), S("z"))
s.removeprefix(S("a"))
s.removesuffix(S("ab"))
s + S("x")
s + 1
"x" + s
1 + s
s * 2
2 * s
s * 2.0
S("%s-%d") % ("a", 2)
"%s!" % s
S("%s") % s
s.__rmod__("a%s")
s[1]
s[1:3]
s[::-1]
s["a"]
list(s)
list(reversed(s))
s == "abcab"
s == S("abcab")
s < "b"
s < S("b")
s < 3
s >= "a"
s == 3
s != "x"
"a" < s
S("b") in s
"b" in s
3 in s
"b" in S("abc")
int(S("12"))
float(S("1.5"))
complex(S("1+2j"))
int(S("x"))
hash(s) == hash("abcab")
str(s)
repr(s)
S(12)
S(S("q"))
S(b"x")
S()
s.encode()
s.encode(None, None)
s.encode("ascii", "strict")
S("{}{a}").format(1, a=2)
S("{a}").format_map({"a": 1})
s.center(9, "*")
s.zfill(8)
s.translate({97: "z"})
s.expandtabs()
s.expandtabs(tabsize=4)
s.split(sep="c", maxsplit=1)
s.count("a", 1)
s.count("a", end=2)
s.foo
s.title().swapcase()
{s: 1}[S("abcab")]
copy.copy(s)
copy.deepcopy(s)
s.__getnewargs__()
"-".join([s])
"abcab".find(s)
format(s)
f"{s:>8}"
bool(S(""))
s.isalpha()
s.splitlines()
s.lower("x")
""".strip().split("\n"):
    show(expression)
print(S("a\nb").splitlines(True))


class Sub(S):
    pass


sub = Sub("ab")
sub.tag = 1
print(type(sub + "c").__name__, type(sub[0]).__name__, type(sub.upper()).__name__, type("c" + sub).__name__)
print(type("%s" % sub).__name__, isinstance(sub * 2, Sub), copy.copy(sub).tag, isinstance(sub, str))
print(sorted([S("b"), S("a"), S("c")]), "".join(map(str, sub)))
print([name for name in dir(str) if not hasattr(S, name)])
