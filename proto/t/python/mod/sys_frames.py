# SPDX-License-Identifier: MIT
import sys
def probe(x):
    f = sys._getframe()
    print(f.f_code.co_name, f.f_lineno, f.f_locals['x'])
    print(f.f_back is sys._getframe(1), f.f_globals is globals())
probe(3)
