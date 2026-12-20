# SPDX-License-Identifier: MIT
def make():
    return "".join(["hello", " world"])


a, b = make(), make()
print(a == b, a is b)
