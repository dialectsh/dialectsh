# SPDX-License-Identifier: MIT
def suspend():
    def inner(x: (yield "parameter")) -> (yield "return"):
        pass

    yield inner.__annotations__


generator = suspend()
print(next(generator), generator.send(int), generator.send(str))


def local():
    # A yield in a local annotation affects scope analysis only.
    item: (yield "unreachable")


print(list(local()))


def fail():
    raise RuntimeError


try:
    def existing(
        value: print("unreachable") = fail(),
    ):
        pass
except RuntimeError as err:
    print("default", err.__traceback__.tb_lineno)


existing = "original"
try:
    @fail()
    def existing(value: print("unreachable")):
        pass
except RuntimeError as err:
    print("decorator", err.__traceback__.tb_lineno, existing)


try:
    def existing(value: int) -> fail():
        pass
except RuntimeError as err:
    print("result", err.__traceback__.tb_lineno, existing)
