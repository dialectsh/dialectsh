# SPDX-License-Identifier: MIT
class Result:
    @property
    def status(self):
        raise RuntimeError("unavailable")


def inspect(result):
    match result:
        case Result(status=code):
            return code
        case _:
            return -1


print(inspect(Result()))
