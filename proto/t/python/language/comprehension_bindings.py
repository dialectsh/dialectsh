# SPDX-License-Identifier: MIT
outer = "module"


def stream():
    # The binding exists even before the first generator step.
    items = ((outer := i) for i in range(3))
    try:
        print(outer)
    except UnboundLocalError:
        print("not yet")
    print(next(items), outer, list(items), outer)
    return lambda: outer


print(stream()(), outer)


def nest():
    value = 0

    def change():
        nonlocal value
        global outer
        print({i: (value := value + i) for i in range(4) if (outer := i * 2)})
        return [[(value := value + j) for j in range(i)] for i in range(4)]

    print(change(), value)


nest()
print(outer, [(lambda: (outer := 9))() for _ in range(2)], outer)
