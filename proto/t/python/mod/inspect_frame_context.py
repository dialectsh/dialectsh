# SPDX-License-Identifier: MIT
import inspect

def where():
    current = inspect.stack()[0]
    print(current.function, current.index, current.code_context[0].strip())
    print(tuple(current.positions))
    print(inspect.getframeinfo(current.frame, 0).code_context)

where()
try:
    5 / 0
except ZeroDivisionError as exc:
    frame = inspect.getinnerframes(exc.__traceback__)[0]
    print(frame.code_context[0].strip(), tuple(frame.positions))
