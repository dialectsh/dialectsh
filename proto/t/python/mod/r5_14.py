# SPDX-License-Identifier: MIT
import os
import tempfile

with tempfile.TemporaryDirectory() as directory:
    previous = os.getcwd()
    os.chdir(directory)
    try:
        import os
        fd = os.open('x', os.O_CREAT | os.O_WRONLY)
        with os.fdopen(fd, 'wb') as f:
            try:
                print(os.write(fd, b'abc'))
            except Exception as e:
                print(type(e).__name__)
        try:
            os.write(fd, b"after")
        except OSError as e:
            print(e.errno)
    finally:
        os.chdir(previous)
