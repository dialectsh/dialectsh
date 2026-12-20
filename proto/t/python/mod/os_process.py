# SPDX-License-Identifier: MIT
import os
print(os.system("exit 4"))
with os.popen("echo hi; echo there") as f:
    print(list(f))
print(f.closed)
p = os.popen("printf x; exit 3")
print(p.read(), p.close())
with os.popen("cat >/dev/null", "w") as w:
    print(w.write("hello"))
