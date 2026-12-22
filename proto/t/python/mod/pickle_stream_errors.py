# SPDX-License-Identifier: MIT
import pickle

class Reader:
    @property
    def readline(self):
        raise OSError("closed")

for source in (object(), Reader()):
    try:
        pickle.Unpickler(source)
    except (TypeError, OSError) as exc:
        print(type(exc).__name__, exc)
