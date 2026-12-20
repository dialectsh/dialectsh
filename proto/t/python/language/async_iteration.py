# SPDX-License-Identifier: MIT
"""Manually drive asynchronous context managers, generators and iterators."""


class Pause:
    def __init__(self, token):
        self.token = token

    def __await__(self):
        return (yield self.token)


def drive(coroutine):
    reply = None
    seen = []
    while True:
        try:
            token = coroutine.send(reply)
        except StopIteration as done:
            print(seen, done.value)
            return done.value
        seen.append(token)
        reply = token * 2


class Span:
    def __init__(self, n):
        self.n = n

    def __aiter__(self):
        self.i = 0
        return self

    async def __anext__(self):
        if self.i == self.n:
            raise StopAsyncIteration
        self.i += 1
        return await Pause(self.i)


async def collect():
    seq = []
    async for x in Span(3):
        if x == 4:
            continue
        seq.append(x)
    else:
        seq.append("done")
    assert seq == [2, 6, "done"]
    async for x in Span(2):
        break
    else:
        raise AssertionError("break did not suppress else")
    assert [await Pause(x) async for x in Span(3) if x != 4] == [4, 12]
    assert {x async for x in Span(3)} == {2, 4, 6}
    assert {x: x + 1 async for x in Span(2)} == {2: 3, 4: 5}
    assert [(x, y) for x in range(2) async for y in Span(x)] == [(1, 2)]
    expr = (await Pause(i) for i in [3, 4])
    assert [x async for x in expr] == [6, 8]
    it = aiter(Span(1))
    assert await anext(it) == 2
    assert await anext(it, False) is False
    return seq


drive(collect())


async def echo():
    try:
        x = yield 1
        yield await Pause(x)
    except KeyError:
        yield "caught"
    finally:
        await Pause(10)


async def interact():
    it = echo()
    assert aiter(it) is it
    assert it.ag_code is echo.__code__
    assert await anext(it) == 1
    assert it.ag_suspended and not it.ag_running
    assert await it.asend(3) == 6
    assert await it.athrow(KeyError()) == "caught"
    await it.aclose()
    assert it.ag_frame is it.ag_await is None
    assert await anext(it, "empty") == "empty"
    await it.aclose()
    return "closed"


assert drive(interact()) == "closed"


async def pending():
    yield await Pause(4)


stream = pending()
op = stream.__anext__()
assert iter(op) is op.__await__() is op
assert next(op) == 4 and stream.ag_running
assert stream.ag_await is not None
try:
    next(stream.__anext__())
except RuntimeError:
    pass
else:
    raise AssertionError("concurrent drive allowed")
try:
    op.send(8)
except StopIteration as done:
    assert done.value == 8
else:
    raise AssertionError("missing async generator item")
assert not stream.ag_running
try:
    next(op)
except RuntimeError:
    pass
else:
    raise AssertionError("reused an awaitable")
try:
    next(stream.__anext__())
except StopAsyncIteration:
    pass
else:
    raise AssertionError("missing exhaustion")


class Manager:
    def __init__(self, key):
        self.key = key

    async def __aenter__(self):
        return await Pause(self.key)

    async def __aexit__(self, typ, exc, tb):
        if self.key == 2:
            assert typ is ValueError and exc.__traceback__ is tb
            try:
                raise
            except ValueError as current:
                assert current is exc
        else:
            assert typ is exc is tb is None
        await Pause(-self.key)
        return self.key == 2


async def manage():
    async with Manager(1) as first, Manager(2) as second:
        assert (first, second) == (2, 4)
        raise ValueError("suppress")
    async with Manager(3) as value:
        return value


assert drive(manage()) == 6


async def consume_stop(kind):
    if False:
        yield
    raise kind("invalid stop")


async def stop_errors():
    for kind in (StopIteration, StopAsyncIteration):
        try:
            await anext(consume_stop(kind))
        except RuntimeError as err:
            assert isinstance(err.__cause__, kind)
            assert err.__cause__ is err.__context__
            print(str(err))
        else:
            raise AssertionError("stop escaped from async generator")


drive(stop_errors())


async def reenter():
    assert stream.ag_running
    try:
        op.send(None)
    except ValueError:
        assert not stream.ag_running
    else:
        raise AssertionError("nested send succeeded")
    yield False


stream = reenter()
op = anext(stream)
assert drive(op) is False
assert drive(stream.aclose()) is None
