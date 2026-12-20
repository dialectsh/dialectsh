# SPDX-License-Identifier: MIT
import re, copy
p = re.compile('x')
print(copy.copy(p) is p, copy.deepcopy(p) is p)
