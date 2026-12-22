# SPDX-License-Identifier: MIT
import enum, pickle
class Color(enum.Enum):
    RED = 1
    __reduce_ex__ = enum.pickle_by_enum_name
print(pickle.loads(pickle.dumps(Color.RED)) is Color.RED)
print(enum.pickle_by_global_name(Color.RED, 4))
