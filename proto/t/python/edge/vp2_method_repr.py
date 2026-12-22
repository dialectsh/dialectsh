# SPDX-License-Identifier: MIT
class Callback:
    def __repr__(self):
        raise RuntimeError("unavailable")


for wrapper in (staticmethod, classmethod):
    print(repr(wrapper(None)), repr(wrapper(False)))
    try:
        repr(wrapper(Callback()))
    except RuntimeError as err:
        print(err)
