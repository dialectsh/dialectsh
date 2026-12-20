# SPDX-License-Identifier: MIT
import re
s = re.Scanner([(r'\d+', lambda s, v: int(v)), (' +', None)])
print(s.scan('12 3?'))
print(re.compile('a').scanner('ba').search().span())
