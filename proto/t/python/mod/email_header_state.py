# SPDX-License-Identifier: MIT
import copy
import pickle
from email.headerregistry import HeaderRegistry

x = HeaderRegistry()('Subject', 'test')
for h in (copy.deepcopy(x), pickle.loads(pickle.dumps(x))):
    print(h.name, str(h), h.defects)
