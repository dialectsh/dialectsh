# SPDX-License-Identifier: MIT
import asyncio


async def events():
    try:
        yield 1
    finally:
        await asyncio.sleep(0)
        print("released")


async def main():
    stream = events()
    print(await anext(stream))
    await stream.aclose()
    await stream.aclose()
    print("end")


asyncio.run(main())


class Pause:
    def __await__(self):
        yield "paused"


async def work():
    try:
        await Pause()
    finally:
        print("coroutine closed")


task = work()
print(task.send(None))
task.close()
