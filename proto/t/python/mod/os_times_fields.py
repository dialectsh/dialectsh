# SPDX-License-Identifier: MIT
import os
t = os.times()
print(isinstance(t, os.times_result), all(isinstance(v, float) for v in t))
print(tuple(t) == (t.user, t.system, t.children_user, t.children_system, t.elapsed))
