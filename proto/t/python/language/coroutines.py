# SPDX-License-Identifier: MIT
"""Drive nested await, throw and close without an event loop."""


def rejects(kind, call, *args):
    try:
        call(*args)
    except kind as exc:
        return exc
    raise AssertionError("call unexpectedly succeeded")


class Pause:
    def __init__(self, value):
        self.value = value

    def __await__(self):
        reply = yield self.value
        return reply


events = []


def decorate(fn):
    events.append(fn.__name__)
    return fn


@decorate
async def transform(x, *, scale):
    events.append("start")
    return scale * await Pause(x) ** 2


async def outer(x):
    return await transform(x, scale=2)


c = outer(5)
assert events == ["transform"]
assert type(c).__name__ == "coroutine"
assert c.cr_code is outer.__code__
assert c.cr_await is None and not c.cr_suspended and not c.cr_running
first = c.cr_frame
assert first.f_code is c.cr_code
rejects(TypeError, iter, c)
rejects(TypeError, next, c)
rejects(TypeError, c.send, 1)
wrapper = c.__await__()
assert iter(wrapper) is wrapper
assert not hasattr(wrapper, "__await__")
assert next(wrapper) == 5
inner = c.cr_await
assert c.cr_suspended and c.cr_frame is first
assert inner.cr_code is transform.__code__
assert inner.cr_suspended and type(inner.cr_await).__name__ == "generator"
done = rejects(StopIteration, wrapper.send, 3)
assert done.value == 18
assert c.cr_frame is c.cr_await is inner.cr_frame is None
rejects(RuntimeError, next, wrapper)
rejects(RuntimeError, c.throw, LookupError)
assert c.close() is None
print(events, done.value)


class Direct:
    def __await__(self):
        return self

    def __iter__(self):
        raise AssertionError("__await__ already returned an iterator")

    def __next__(self):
        return "pause"

    def send(self, value):
        raise StopIteration((value, 42))


async def accept(obj):
    return await obj


c = accept(Direct())
assert c.send(None) == "pause"
assert rejects(StopIteration, c.send, False).value == (False, 42)
rejects(TypeError, accept(42).send, None)


class Invalid:
    def __await__(self):
        return [42]


rejects(TypeError, accept(Invalid()).send, None)
c = accept(Pause("busy"))
assert c.send(None) == "busy"
rejects(RuntimeError, accept(c).send, None)
assert c.close() is None


async def paused():
    try:
        return await Pause("waiting")
    finally:
        events.append("clean")


async def protected():
    try:
        raise LookupError("original")
    except LookupError as active:
        try:
            return await paused()
        except ValueError as injected:
            assert injected.__context__ is active
            frames = []
            tb = injected.__traceback__
            while tb:
                frames.append(tb.tb_frame.f_code.co_name)
                tb = tb.tb_next
            assert frames == ["protected", "paused", "__await__"]
            print(frames)
            return "handled"


c = protected()
assert c.send(None) == "waiting"
assert rejects(StopIteration, c.throw, ValueError).value == "handled"
c = protected()
assert c.send(None) == "waiting"
assert c.close() is None and c.close() is None
assert events == ["transform", "start", "clean", "clean"]
c = protected()
assert c.close() is None
rejects(RuntimeError, c.send, None)


async def bad_stop():
    raise StopIteration(12)


err = rejects(RuntimeError, bad_stop().send, None)
assert isinstance(err.__cause__, StopIteration)
assert err.__context__ is err.__cause__ and err.__cause__.value == 12


async def reenter():
    assert running.cr_running
    rejects(ValueError, running.send, None)
    return 17


running = reenter()
assert rejects(StopIteration, running.send, None).value == 17
