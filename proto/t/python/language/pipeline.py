# SPDX-License-Identifier: MIT
"""One program to exercise binding, dispatch, suspension and unwinding."""


class Rejected(ValueError):
    pass


def count_calls(fn):
    calls = 0

    def counted(*args, **kwargs):
        nonlocal calls
        calls += 1
        return calls, fn(*args, **kwargs)

    return counted


class Batch:
    def __init__(self, values):
        self.values = values

    def __enter__(self):
        print("begin", len(self.values))
        return self

    def __exit__(self, error_type, error, traceback):
        if error_type is Rejected:
            print("rejected", error.args[0])
            return True
        print("end")

    def __iter__(self):
        try:
            yield from self.values
        finally:
            print("stream closed")

    @count_calls
    def scale(self, value, /, *, factor=2):
        if value < 0:
            raise Rejected(value)
        return value * factor


def process(values):
    rows = []
    with Batch(values) as batch:
        stream = iter(batch)
        try:
            for n in stream:
                rows.append(batch.scale(n, factor=3))
        finally:
            stream.close()
    return {i: value for i, value in rows if value}


print(process([0, 1, 2]))
print(process([3, -1, 4]))
