# SPDX-License-Identifier: MIT
import fileinput
f = fileinput.input(['-'])
print(fileinput._state is f, fileinput.lineno())
fileinput.close()
print(fileinput._state is None)
