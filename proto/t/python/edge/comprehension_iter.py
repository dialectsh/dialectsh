# SPDX-License-Identifier: MIT
class Source:
    def __init__(self):
        self.calls = 0

    def __iter__(self):
        self.calls += 1
        print("acquire", self.calls)
        return self if self.calls == 1 else iter([8, 9])

    def __next__(self):
        raise StopIteration

print(list(Source()))
stream = (x for x in Source())
print("created")
print(list(stream))
print([x for x in Source()])
print(sorted({x for x in Source()}))
print({x: x for x in Source()})
print([y for x in [1] for y in Source()])
print(list(y for x in [1] for y in Source()))
stream = (x for x in range(2))
stream.gi_frame.f_locals[".0"] = [4, 5]
print(list(stream))

class AsyncSource:
    def __aiter__(self):
        print("async acquire")
        return self

    async def __anext__(self):
        raise StopAsyncIteration

async def inspect():
    print([x async for x in AsyncSource()])
    print([x for k in [1] async for x in AsyncSource()])
    stream = (x async for x in AsyncSource())
    print("first")
    print([x async for x in stream])

try:
    inspect().send(None)
except StopIteration:
    pass

def factory():
    return [lambda: i for i in [1]][0]

def nested():
    return [(x for x in range(i)) for i in [3]][0]

class Container:
    h = [lambda: i for i in [1]][0]
    nested = (lambda: i for i in [1])

for item in [factory(), nested(), Container.h, next(Container.nested),
             next((lambda: i for i in [1])), [lambda: j for j in [1]][0]]:
    code = item.gi_code if hasattr(item, "gi_code") else item.__code__
    print(item.__qualname__, code.co_flags)

make = type(lambda: None)
source = (x * 2 for x in range(3))
copy = make(source.gi_code, {})
print(list(copy(iter([2, 4]))), list(source))

def shift(offset):
    return (x + offset for x in [1])

def capture(other):
    return lambda: other

shifted = make(shift(2).gi_code, {}, closure=capture(12).__closure__)
print(list(shifted(iter([3, 5]))))
