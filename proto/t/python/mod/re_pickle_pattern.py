# SPDX-License-Identifier: MIT
import pickle, re
for text in ('(x+)', b'(x+)'):
    p = re.compile(text, re.I)
    restored = pickle.loads(pickle.dumps(p))
    print(restored == p, restored.groups, restored.flags)
