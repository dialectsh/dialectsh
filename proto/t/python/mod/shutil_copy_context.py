# SPDX-License-Identifier: MIT
import shutil, io
from contextlib import contextmanager
@contextmanager
def streams(path, mode):
    print(mode, 'enter')
    buf = io.BytesIO(b'data' if mode == 'rb' else b'')
    try:
        yield buf
    finally:
        print(mode, buf.getvalue())
shutil.open = streams
try:
    shutil.copyfile('source.stream', 'dest.stream')
finally:
    del shutil.open
