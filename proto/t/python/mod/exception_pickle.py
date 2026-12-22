# SPDX-License-Identifier: MIT
# Exceptions pickle and copy through their args and __dict__.
import copy, pickle
class Custom(Exception):
    def __init__(self, a, b):
        super().__init__(a, b)
        self.a = a
for exc in (ValueError(3, "a"), KeyError("k"), FileNotFoundError(2, "missing", "/x"), Custom(1, 2)):
    exc.note = "kept"
    back = pickle.loads(pickle.dumps(exc))
    print(type(back).__name__, back.args, back.note, getattr(back, "filename", None), getattr(back, "a", None))
    print(repr(copy.copy(exc)), copy.deepcopy(exc).note)
print(ValueError(1).__reduce__(), OSError(1, "a", "f", None, "g").__reduce__()[1])
