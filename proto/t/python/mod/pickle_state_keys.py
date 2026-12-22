# SPDX-License-Identifier: MIT
import pickle

class Label:
    def __hash__(self):
        print("hash")
        return 17

class Entry:
    pass

e = Entry()
e.__dict__[Label()] = 42
blob = pickle.dumps(e)
print("load")
other = pickle.loads(blob)
print(list(vars(other).values()))
