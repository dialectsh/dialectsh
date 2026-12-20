# SPDX-License-Identifier: MIT
total = 1


def make(value):
    def forward(amount):
        nonlocal value
        global total
        value += amount
        total += value
        return value

    def read():
        return value

    return forward, read


step, read = make(4)
other, other_read = make(0)
print(step(2))
print(other(3))
print(read())
print(other_read())
print(total)
