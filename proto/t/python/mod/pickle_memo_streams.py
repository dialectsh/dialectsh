# SPDX-License-Identifier: MIT
import io, pickle
f = io.BytesIO()
p = pickle.Pickler(f, 4)
x = [1]
p.dump(x)
p.dump(x)
p.clear_memo()
p.dump(x)
f.seek(0)
u = pickle.Unpickler(f)
a = u.load()
print(a, a is u.load(), a is u.load())
