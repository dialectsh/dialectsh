# SPDX-License-Identifier: MIT
values = [0, 1, 2, 3, 4, 5]
print(values[-2::-2])
values[1:4] = values
print(values)
values[::2] = [9, 8, 7, 6, 5]
print(values)
del values[::-3]
print(values)
print("aé☃z"[::-2])
