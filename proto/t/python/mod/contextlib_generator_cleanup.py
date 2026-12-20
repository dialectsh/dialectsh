# SPDX-License-Identifier: MIT
import gc
from contextlib import contextmanager
from threading import Lock

lock = Lock()


def rows(label):
    try:
        with lock, open(__file__) as stream:
            yield stream
            yield label
    finally:
        print("done", label)


for stream in rows("break"):
    print(stream.closed, lock.locked())
    break
print(stream.closed, lock.locked())


def first():
    for item in rows(label="return"):
        return item


print(first().closed, lock.locked())
try:
    for stream in rows("raise"):
        raise ValueError
except ValueError:
    print(stream.closed, lock.locked())

held = rows("borrowed")
for stream in iter(held):
    break
print(stream.closed, next(held))
held.close()
held.close()
print(stream.closed, lock.locked())


@contextmanager
def resource():
    try:
        yield
    finally:
        print("released")


try:
    with resource():
        raise LookupError
except LookupError:
    print("caught")


def abandon():
    temporary = rows("collected")
    return next(temporary)


stream = abandon()
gc.collect()
print(stream.closed, lock.locked())
