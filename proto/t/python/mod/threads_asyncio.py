# SPDX-License-Identifier: MIT
# asyncio beside threads: a loop in a thread, and calls that wait given to threads
import asyncio, threading, time

start = time.time()


def blocking(n):
    time.sleep(.1)
    return n * n


async def main():
    ticks = 0

    async def tick():
        nonlocal ticks
        while True:
            ticks += 1
            await asyncio.sleep(.01)
    ticker = asyncio.create_task(tick())
    squares = await asyncio.gather(*[asyncio.to_thread(blocking, n) for n in range(5)])
    ticker.cancel()
    return squares, ticks > 3


print(asyncio.run(main()))
results = []
threads = [threading.Thread(target=lambda n=n: results.append(asyncio.run(asyncio.sleep(.05, n)))) for n in range(3)]
for t in threads:
    t.start()
for t in threads:
    t.join()
print(sorted(results))


async def late():
    await asyncio.sleep(5)


async def limited():
    try:
        await asyncio.wait_for(late(), .1)
    except asyncio.TimeoutError:
        return "limit"


print(asyncio.run(limited()))
print(time.time() - start < 12)
