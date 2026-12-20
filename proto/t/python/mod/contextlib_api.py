# SPDX-License-Identifier: MIT
from contextlib import contextmanager, ExitStack, suppress, redirect_stdout, closing, nullcontext
import io
log = []
@contextmanager
def context(x):
    try:
        yield x
    finally:
        log.append(x)
with ExitStack() as stack:
    stack.callback(log.append, 2)
    assert stack.enter_context(context(1)) == 1
    with suppress(ValueError):
        raise ValueError()
assert log == [1,2]
with closing(io.StringIO()) as f:
    with redirect_stdout(f), nullcontext(5) as x:
        print(x)
    assert f.getvalue() == "5\n"
assert f.closed
print("ok")
