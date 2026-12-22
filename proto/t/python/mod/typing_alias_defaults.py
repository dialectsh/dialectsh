# SPDX-License-Identifier: MIT
import typing as t

for alias in (t.Generator[int], t.Generator[int, str], t.AsyncGenerator[int],
              t.ContextManager[int], t.AsyncContextManager[str]):
    print(t.get_args(alias))
for cls, args in [(t.Generator, ()), (t.Dict, (str,)), (t.List, (int, str)), (t.Hashable, int)]:
    try:
        cls[args]
    except TypeError as exc:
        print(exc)
