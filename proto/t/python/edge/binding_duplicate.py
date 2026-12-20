# SPDX-License-Identifier: MIT
def evaluated(value):
    print(value)
    return {"name": value}


def invoke(**kwargs):
    print("entered")


try:
    invoke(**evaluated(1), **evaluated(2))
except TypeError:
    print("duplicate")
