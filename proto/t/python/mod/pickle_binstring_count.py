# SPDX-License-Identifier: MIT
import pickle

for n in (-1, -2147483648, 2):
    try:
        print(pickle.loads(b"T" + n.to_bytes(4, "little", signed=True) + b"ab."))
    except pickle.UnpicklingError as exc:
        print(exc)
