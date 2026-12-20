# SPDX-License-Identifier: MIT
def nested():
    raise

def f(when):
    try:
        raise ValueError()
    except Exception as e:
        if when:
            e.__traceback__ = None
        if when == 1:
            raise
        nested()

for i in range(3):
    try:
        f(i)
    except ValueError as exc:
        t = exc.__traceback__
        while t:
            print(t.tb_frame.f_code.co_name, t.tb_lineno)
            t = t.tb_next
