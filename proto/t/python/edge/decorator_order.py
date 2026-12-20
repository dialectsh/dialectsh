# SPDX-License-Identifier: MIT
def decorate(label):
    print("eval:" + label)

    def apply(fn):
        print("apply:" + label)

        def wrapped(*args, **kwargs):
            print("call:" + label)
            return fn(*args, **kwargs)

        return wrapped

    return apply


@decorate("first")
@decorate("second")
def calc(x, /, *, y=3):
    return x + y


print(calc(*(4,), **{"y": 2}))
