# SPDX-License-Identifier: MIT
import warnings as w
with w.catch_warnings(record=True) as seen:
    w.simplefilter('always')
    w.filterwarnings('ignore', 'skip', RuntimeWarning)
    w.warn("SKIP that", RuntimeWarning)
    w.warn("hello")
    w.warn(RuntimeWarning("oops"))
    print([(str(x.message), x.category.__name__) for x in seen])
    w.simplefilter("error")
    try:
        w.warn("stop")
    except UserWarning as e:
        print(e)
with w.catch_warnings(record=True) as seen:
    w.warn_explicit("hello", UserWarning, filename="foo.py", lineno=5)
    print(seen[0].filename, seen[0].lineno)
