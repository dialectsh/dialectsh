# SPDX-License-Identifier: MIT
import marshal as m
v = [None,True,False,-2,2**120,-2**77,1.5,2+3j,"å","abc",b"x",(),{1:False},{1},frozenset([3])]
print(m.version, [m.loads(m.dumps(v,i)) == v for i in range(5)])
v.append(v)
x = m.loads(m.dumps(v))
print(x[-1] is x, m.dumps(42,2), m.loads(b'\xe9*\x00\x00\x00'))
