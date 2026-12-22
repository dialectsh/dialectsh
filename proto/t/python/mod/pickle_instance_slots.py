# SPDX-License-Identifier: MIT
import pickle

class Dynamic:
    def __getattr__(self, name):
        if name == "__slots__":
            raise RuntimeError("no metadata")
        raise AttributeError(name)

for protocol in (0, 1, 2):
    try:
        pickle.dumps(Dynamic(), protocol)
        print("saved")
    except RuntimeError as err:
        print(err)
