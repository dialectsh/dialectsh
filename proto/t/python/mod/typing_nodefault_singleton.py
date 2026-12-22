# SPDX-License-Identifier: MIT
import typing
import pickle

marker = typing.NoDefault
print(type(marker)() is marker, marker.__reduce__())
print(all(pickle.loads(pickle.dumps(marker, i)) is marker for i in range(6)))
