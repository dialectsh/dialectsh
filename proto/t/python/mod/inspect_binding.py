# SPDX-License-Identifier: MIT
import inspect, pickle
class C:
    def f(self, a, *, b=False): pass
c = C()
print(inspect.getcallargs(c.f, 1) == dict(self=c, a=1, b=False))
s = inspect.signature(c.f)
print(pickle.loads(pickle.dumps(s)) == s)
print(pickle.loads(pickle.dumps(s.bind(3))).arguments)
