# SPDX-License-Identifier: MIT
import string as s
assert len(s.printable) == 100
t = s.Template("$x $$ ${y}")
assert t.safe_substitute(x=3) == "3 $ ${y}"
assert t.substitute(dict(x=1,y=False)) == "1 $ False"
assert s.Formatter().format("{0:03d}", 7) == "007"
print("ok")
