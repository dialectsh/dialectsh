# SPDX-License-Identifier: MIT
import pickle

class Box:
    def __init__(self, value):
        self.value = value

print(pickle.loads(b"(I8\ni__main__\nBox\n.").value)
print(vars(pickle.loads(b"(c__main__\nBox\no.")))
