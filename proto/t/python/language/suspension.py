# SPDX-License-Identifier: MIT
def stream():
    try:
        print(items.gi_running, items.gi_suspended)
        yield "pause"
    finally:
        print(items.gi_running, items.gi_suspended)


items = stream()
print(items.gi_running, items.gi_suspended)
print(next(items))
print(items.gi_running, items.gi_suspended)
items.close()
print(items.gi_running, items.gi_suspended)


class Finished:
    def __iter__(self):
        return self

    def __next__(self):
        err = StopIteration(4)
        print(err.args, err.value)
        del err.value
        print(err.args, err.value)
        err.value = False
        print(err.args, err.value)
        raise err


def delegate():
    result = yield from Finished()
    yield result


print(list(delegate()))
