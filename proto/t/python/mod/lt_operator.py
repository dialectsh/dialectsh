# SPDX-License-Identifier: MIT
import operator as op, pickle
for f in (op.itemgetter(1), op.attrgetter("__class__.__name__"), op.methodcaller("format", x=4)):
    print(pickle.loads(pickle.dumps(f))("{x}"))
print(op.call(len, "abc"))
