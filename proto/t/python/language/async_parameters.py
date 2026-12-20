# SPDX-License-Identifier: MIT
from __future__ import annotations

events = []
class Pause:
    def __await__(self):
        reply = yield "payload"
        return reply * 2

class Collector[T]:
    type Entry = tuple[T, Payload]

    async def accept[U](self, value: U) -> tuple[T, U]:
        try:
            events.append(("got", value))
            return T, U, await Pause()
        finally:
            events.append("released")

Payload = bytes
fn = Collector.accept
print(fn.__code__.co_flags, fn.__type_params__, fn.__annotations__)
print(Collector.Entry.__value__)
coro = Collector[int]().accept("hi")
print(coro.send(None), events)
try:
    coro.send(21)
except StopIteration as exc:
    print(exc.value, events)

code = compile('async def inner[A](a: list[A]) -> Missing: return A', 'inner', 'exec')
env = {}
exec(code, env)
print(env['inner'].__code__.co_flags, env['inner'].__annotations__)
