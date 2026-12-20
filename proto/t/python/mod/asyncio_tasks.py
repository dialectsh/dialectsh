# SPDX-License-Identifier: MIT
import asyncio as a
import threading
async def steps():
    for i in range(3):
        await a.sleep(0)
        yield i
async def fail():
    raise ValueError("oops")
async def main():
    q = a.Queue(1)
    lock = a.Lock()
    async def put():
        async with a.Semaphore(1):
            async for i in steps():
                await q.put(i)
            await q.join()
    async def get():
        async with lock:
            values = []
            for i in range(3):
                values.append(await q.get())
                q.task_done()
            return values
    print(await a.gather(put(), get()))
    x = a.sleep(0, result=False)
    print(a.iscoroutine(x), await x)
    values = await a.gather(fail(), a.sleep(0, 3), return_exceptions=True)
    print(type(values[0]).__name__, values[1])
    event = a.Event()
    a.get_running_loop().call_later(.001, event.set)
    print(await event.wait())
    task = a.create_task(a.sleep(30))
    await a.sleep(0)
    task.cancel()
    try:
        await task
    except a.CancelledError:
        print(task.done(), task.cancelled())
    try:
        await a.wait_for(a.sleep(30), .001)
    except TimeoutError:
        print("wait_for")
    try:
        async with a.timeout(.001):
            await a.sleep(30)
    except TimeoutError:
        print("timeout")
    tasks = [a.create_task(a.sleep(0,i)) for i in range(3)]
    done, pending = await a.wait(tasks)
    print(len(done), len(pending))
    print(sorted([await x for x in a.as_completed(tasks)]))
    print(sorted([x.result() async for x in a.as_completed(tasks)]))
    return 7
print(a.run(main()))
loop = a.new_event_loop()
loop.call_soon(print, "soon")
print(loop.run_until_complete(a.sleep(0, 8)))
async def offload():
    job = a.create_task(a.to_thread(lambda: threading.current_thread() is threading.main_thread()))
    while not job.done():
        await a.sleep(.001)
    return await job
print(loop.run_until_complete(offload()))
loop.close()
