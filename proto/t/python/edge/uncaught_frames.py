# SPDX-License-Identifier: MIT
def fail(n):
    if n:
        return fail(n - 1)
    return 3 // n


def outer():
    try:
        fail(2)
    finally:
        print("cleanup")


outer()
