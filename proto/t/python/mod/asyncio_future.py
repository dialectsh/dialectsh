# SPDX-License-Identifier: MIT
# asyncio.Future, done callbacks, loop.create_future, ensure_future and isfuture.
import asyncio
async def main():
    loop = asyncio.get_running_loop()
    fut = loop.create_future()
    seen = []
    fut.add_done_callback(lambda f: seen.append(f.result()))
    loop.call_later(0.01, fut.set_result, 42)
    print(await fut, isinstance(asyncio.current_task(), asyncio.Future))
    await asyncio.sleep(0)
    print(seen)
    f2 = asyncio.Future()
    f2.set_exception(ValueError("x"))
    try: await f2
    except ValueError as e: print("err", e)
    f3 = asyncio.Future(); print(f3.cancel(), f3.cancelled(), f3.done())
    try: f3.set_result(1)
    except asyncio.InvalidStateError: print("invalid")
    t = asyncio.ensure_future(asyncio.sleep(0, 'slept')); print(await t, asyncio.isfuture(t), asyncio.isfuture(3))
    done = []
    t2 = asyncio.create_task(asyncio.sleep(0, 7)); t2.add_done_callback(lambda t: done.append(t.result()))
    await t2; await asyncio.sleep(0); print(done)
    print(await asyncio.gather(t2, f2, return_exceptions=True))
asyncio.run(main())
loop = asyncio.new_event_loop()
f = loop.create_future()
loop.call_soon(f.set_result, 'soon')
print(loop.run_until_complete(f))
loop.close()
